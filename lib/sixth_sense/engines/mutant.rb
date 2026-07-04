# frozen_string_literal: true

require "rubygems"
require "json"
require "open3"
require "rbconfig"

require_relative "../framework_adapter"
require_relative "../mutation_engine"
require_relative "../mutation_cache"
require_relative "../mutation_matrix_producer"
require_relative "../mutation_score_cache_writer"

module SixthSense
  module Engines
    class Mutant < MutationEngine
      SUPPORTED_ENGINE = "ruby"

      def initialize(config: {})
        @config = config
      end

      def availability
        return Availability.new(available: true, reason: "sixth_sense matrix producer is available") if matrix_mode?
        return Availability.new(available: true, reason: "sixth_sense built-in score producer is available") if builtin_score_engine?

        external = external_availability
        return external if external.available? || external_score_engine?

        Availability.new(available: true, reason: "sixth_sense built-in score producer fallback is available")
      end

      def external_availability
        return Availability.new(available: false, reason: "mutant requires CRuby") unless RUBY_ENGINE == SUPPORTED_ENGINE
        mutant_spec = gem_spec("mutant")
        return Availability.new(available: false, reason: "mutant gem is not installed") unless mutant_spec
        return Availability.new(available: false, reason: "mutant-rspec gem is not installed") unless gem_installed?("mutant-rspec")
        unless supported_mutant_version?(mutant_spec.version)
          return Availability.new(available: false, reason: "mutant #{mutant_spec.version} does not satisfy #{@config.fetch("version_requirement", ">= 0")}")
        end

        Availability.new(available: true, reason: "mutant and mutant-rspec are available")
      end

      def plan(sut_units:, test_files:)
        configured = test_files.flat_map { |test_file| Array(test_file.metadata&.fetch(:mutation_subjects, [])) }
        subjects = (configured + sut_units.flat_map { |unit| expressions_for(unit) }).uniq
        MutationPlan.new(
          engine: "mutant",
          mode: @config.fetch("mode", "score"),
          subjects: subjects,
          test_files: test_files.map(&:path),
          source_units: sut_units.map(&:to_h)
        )
      end

      def run(plan, cache:)
        return failed_result(plan, ["sixth_sense", "mutation-run"], "mutation plan has no subjects") if plan.subjects.empty?
        return run_matrix(plan, cache: cache) if matrix_mode?(plan.mode)
        return run_builtin_score(plan, cache: cache) if builtin_score_engine? || requires_builtin_score?(plan)

        available = external_availability
        unless available.available?
          return failed_result(plan, command_for(plan, cache: cache), "mutation engine unavailable: #{available.reason}")
        end
        begin
          neutral_run!(plan)
        rescue Error => error
          return failed_result(plan, command_for(plan, cache: cache), error.message)
        end
        command = command_for(plan, cache: cache)
        stdout, stderr, status = Open3.capture3(*command)
        MutationScoreCacheWriter.new(cache: cache).write(plan, stdout: stdout, stderr: stderr) if status.success? && cache
        MutationRunResult.new(
          plan: plan,
          command: command,
          success: status.success?,
          stdout: stdout,
          stderr: stderr,
          status: status.exitstatus
        )
      end

      private

      def matrix_mode?(mode = @config.fetch("mode", "score"))
        mode.to_s == "matrix"
      end

      def builtin_score_engine?
        @config.fetch("score_engine", "auto").to_s == "builtin"
      end

      def external_score_engine?
        @config.fetch("score_engine", "auto").to_s == "mutant"
      end

      def requires_builtin_score?(plan)
        return false if external_score_engine?

        !external_availability.available? || plan_frameworks(plan).any? { |framework| framework != :rspec }
      end

      def plan_frameworks(plan)
        plan.test_files.filter_map do |path|
          FrameworkAdapter.for_path(path)&.new&.parse(path)&.framework
        end
      end

      def run_matrix(plan, cache:)
        producer = MutationMatrixProducer.new(config: @config)
        begin
          producer.neutral_run!(plan.test_files)
        rescue Error => error
          write_unstable_cache(plan, cache, error.message) if cache
          return failed_result(plan, ["sixth_sense", "mutation-run", "--mutation-mode", "matrix"], error.message)
        end
        result = producer.run(plan)
        result.write(cache)
        MutationRunResult.new(
          plan: plan,
          command: ["sixth_sense", "mutation-run", "--mutation-mode", "matrix"],
          success: true,
          stdout: JSON.generate(result.payload),
          stderr: "",
          status: 0
        )
      end

      def run_builtin_score(plan, cache:)
        producer = MutationMatrixProducer.new(config: @config)
        begin
          producer.neutral_run!(plan.test_files)
        rescue Error => error
          write_unstable_cache(plan, cache, error.message) if cache
          return failed_result(plan, ["sixth_sense", "mutation-run", "--mutation-mode", "score"], error.message)
        end

        result = producer.run(plan)
        score = score_for(result.payload)
        MutationScoreCacheWriter.new(cache: cache).write_score(plan, score) if cache
        stdout = JSON.generate(
          {
            "engine" => "sixth_sense/matrix",
            "mode" => "score",
            "mutation_score" => score,
            "source_mode" => "built_in_matrix"
          }
        )
        MutationRunResult.new(
          plan: plan,
          command: ["sixth_sense", "mutation-run", "--mutation-mode", "score", "--score-engine", "builtin"],
          success: true,
          stdout: stdout,
          stderr: "",
          status: 0
        )
      end

      def score_for(payload)
        mutants = payload.fetch("subjects", []).flat_map { |subject| subject.fetch("mutants", []) }
        countable = mutants.reject { |mutant| mutant.fetch("status", "alive") == "skipped" }
        return 0.0 if countable.empty?

        killed = countable.count do |mutant|
          status = mutant.fetch("status", "alive")
          status == "killed" || (status == "timeout" && @config.fetch("timeout_policy", "killed").to_s == "killed")
        end
        killed.to_f / countable.length
      end

      def failed_result(plan, command, message)
        MutationRunResult.new(
          plan: plan,
          command: command,
          success: false,
          stdout: JSON.generate({ error: message }),
          stderr: message,
          status: 1
        )
      end

      def gem_installed?(name)
        Gem::Specification.find_all_by_name(name).any?
      end

      def gem_spec(name)
        Gem::Specification.find_all_by_name(name).first
      end

      def supported_mutant_version?(version)
        Gem::Requirement.new(@config.fetch("version_requirement", ">= 0")).satisfied_by?(version)
      rescue Gem::Requirement::BadRequirementError
        false
      end

      def expressions_for(unit)
        return unit.constants if unit.methods.empty?

        unit.constants.flat_map do |constant|
          [constant] + unit.methods.map { |method_name| "#{constant}##{method_name}" }
        end
      end

      def command_for(plan, cache:)
        command = ["mutant", "run", "--integration", "rspec", "--usage", @config.fetch("usage", "opensource")]
        command.concat(["-I", @config.fetch("load_path", "lib")])
        timeout = @config.fetch("timeout", nil)
        command.concat(["--mutation-timeout", timeout.to_s]) if timeout
        jobs = @config.fetch("jobs", nil)
        command.concat(["--jobs", jobs.to_s]) if jobs && jobs != "auto"
        command.concat(["--env", "SIXTH_SENSE_CACHE=#{cache}"]) if cache
        plan.test_files.each do |test_file|
          command.concat(["--integration-argument", test_file])
        end
        plan.subjects.each do |subject|
          command.concat(["--start-subject", subject])
        end
        command
      end

      def write_unstable_cache(plan, cache, message)
        mutation_cache = MutationCache.new(root: cache)
        plan.test_files.each do |test_file|
          mutation_cache.write(
            Model::TestFile.new(path: test_file, framework: :rspec, test_cases: [], sut_candidates: []),
            {
              "version" => 1,
              "engine" => "sixth_sense/matrix",
              "mode" => "matrix",
              "metadata" => {
                "warnings" => [
                  {
                    "type" => "unstable_baseline",
                    "message" => message
                  }
                ]
              },
              "subjects" => []
            }
          )
        end
      end

      def neutral_run!(plan)
        runs = @config.fetch("neutral_runs", 2).to_i
        statuses = runs.times.map do
          command = [RbConfig.ruby, "-I", @config.fetch("load_path", "lib"), "-e", "require 'rspec/core'; require 'rspec/expectations'; exit RSpec::Core::Runner.run(ARGV)", "--", "--options", File::NULL, *plan.test_files]
          _stdout, stderr, status = Open3.capture3(*command)
          raise Error, "neutral run failed: #{stderr}" unless status.success?

          status.exitstatus
        end
        raise Error, "neutral run was unstable" unless statuses.uniq.length == 1
      end
    end
  end
end
