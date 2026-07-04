# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"

require_relative "adapters/minitest"
require_relative "adapters/rspec"
require_relative "adapters/test_unit"
require_relative "framework_adapter"
require_relative "mutation_cache"
require_relative "mutation_matrix_mutant_generator"

module SixthSense
  class MutationMatrixResult
    attr_reader :payload
    def initialize(payload)
      @payload = payload
    end

    def write(cache_root)
      cache = MutationCache.new(root: cache_root)
      test_files.each do |test_file|
        cache.write(Model::TestFile.new(path: test_file, framework: :rspec, test_cases: [], sut_candidates: []), payload_for(test_file))
      end
    end

    private

    def test_files
      payload.fetch("test_files")
    end

    def payload_for(test_file)
      subjects = payload.fetch("subjects").map do |subject|
        subject.merge(
          "mutants" => subject.fetch("mutants").map do |mutant|
            killed_by = Array(mutant["killed_by"]).select { |id| id.start_with?(test_file) }
            executed = Array(mutant["executed"]).select { |id| id.start_with?(test_file) }
            mutant.merge("killed_by" => killed_by, "executed" => executed)
          end
        )
      end
      payload.merge("subjects" => subjects)
    end
  end

  class MutationMatrixProducer
    def initialize(config: {})
      @config = config
    end

    # Paper basis: Luo et al. 2014 (doi:10.1145/2635868.2635920) motivates
    # isolating flaky/unstable baseline behavior before mutation analysis.
    def neutral_run!(test_files)
      runs = neutral_runs.times.map do
        test_cases(test_files).map do |entry|
          [entry.fetch(:test_case).id, run_test_case(entry)]
        end
      end
      failed = runs.flatten(1).find { |_id, status| status != :passed }
      raise Error, "neutral run failed for #{failed.fetch(0)}: #{failed.fetch(1)}" if failed
      raise Error, "neutral run was unstable" unless runs.uniq.length == 1
    end

    # Paper basis: Jia/Harman 2011 (doi:10.1109/TSE.2010.62) defines mutation
    # testing over generated mutants; this produces the per-test kill matrix
    # consumed by mutation adequacy and redundancy analyzers.
    def run(plan)
      selection = MutationMatrixMutantGenerator.new(config: @config).generate(plan)
      mutants = selection.fetch(:mutants)
      sampling = selection.fetch(:sampling)
      subjects = plan.source_units.map do |unit|
        source_mutants = mutants.select { |mutant| File.expand_path(mutant.path) == File.expand_path(unit.fetch(:path) { unit["path"] }) }
        {
          "expression" => Array(unit[:constants] || unit["constants"]).first.to_s,
          "source_digest" => digest_for(unit.fetch(:path) { unit["path"] }),
          "mutants" => source_mutants.map { |mutant| execute_mutant(mutant, plan.test_files) }
        }
      end
      MutationMatrixResult.new(
        {
          "version" => 1,
          "engine" => "sixth_sense/matrix",
          "mode" => "matrix",
          "test_files" => plan.test_files,
          "metadata" => {
            "timeout_policy" => timeout_policy,
            "sampling" => sampling,
            "warnings" => sampling.fetch("sampled") ? ["mutation sample truncated to #{sampling.fetch("selected_count")} of #{sampling.fetch("generated_count")} generated mutants"] : []
          },
          "subjects" => subjects
        }
      )
    end

    private

    # Paper basis: Koochakzadeh/Garousi 2010 (doi:10.1155/2010/932686) uses
    # killed-mutant sets per test for redundancy; every test is run to record
    # killed_by instead of using fail-fast mutation scoring.
    def execute_mutant(mutant, test_files)
      return skipped_mutant(mutant) if mutant.status == "skipped"

      killed_by = []
      executed = []
      timed_out = []
      with_mutation(mutant) do
        test_cases(test_files).each do |test_case|
          executed << test_case.fetch(:test_case).id
          case run_test_case(test_case)
          when :passed
            next
          when :timeout
            timed_out << test_case.fetch(:test_case).id
            killed_by << test_case.fetch(:test_case).id if timeout_policy == "killed"
          else
            killed_by << test_case.fetch(:test_case).id
          end
        end
      end
      {
        "id" => mutant.id,
        "operator" => mutant.operator,
        "location" => { "file" => mutant.path, "line" => mutant.line },
        "diff" => "-#{mutant.original}+#{mutant.replacement}",
        "status" => mutant_status(killed_by, timed_out),
        "killed_by" => killed_by,
        "executed" => executed,
        "timed_out" => timed_out,
        "metadata" => { "timeout_policy" => timeout_policy }
      }
    end

    def with_mutation(mutant)
      original = File.read(mutant.path)
      File.write(mutant.path, mutated_source(original, mutant))
      yield
    ensure
      File.write(mutant.path, original) if original
    end

    def mutated_source(original, mutant)
      range = mutant.metadata["range"] || mutant.metadata[:range]
      return line_mutated_source(original, mutant) unless range

      start_offset = range["start"] || range[:start]
      end_offset = range["end"] || range[:end]
      original.byteslice(0, start_offset) + mutant.replacement + original.byteslice(end_offset, original.bytesize - end_offset).to_s
    end

    def line_mutated_source(original, mutant)
      lines = original.lines
      lines[mutant.line - 1] = mutant.replacement
      lines.join
    end

    def test_cases(test_files)
      @test_cases_by_paths ||= {}
      key = test_files.join(File::PATH_SEPARATOR)
      return @test_cases_by_paths[key] if @test_cases_by_paths.key?(key)

      test_files.flat_map do |path|
        adapter, test_file = parse_test_file(path)
        test_file.test_cases.reject { |test_case| test_case.metadata[:pending] }.map do |test_case|
          { adapter: adapter, framework: test_file.framework, test_case: test_case }
        end
      end.then { |cases| @test_cases_by_paths[key] = cases }
    end

    def parse_test_file(path)
      adapter_class = FrameworkAdapter.for_path(path)
      raise Error, "no framework adapter accepted #{path}" unless adapter_class

      adapter = adapter_class.new
      [adapter, adapter.parse(path)]
    end

    def run_test_case(entry)
      run_command(test_command(entry))
    end

    def test_command(entry)
      custom_command = entry.fetch(:adapter).mutation_test_command(test_case: entry.fetch(:test_case), config: @config)
      return custom_command if custom_command

      framework = entry.fetch(:framework)
      test_case = entry.fetch(:test_case)
      case framework
      when :rspec
        [ruby, *load_path_args, "-e", rspec_runner_source, "--", "--options", File::NULL, "#{test_case.location.path}:#{test_case.location.line}"]
      when :minitest
        [ruby, *load_path_args, "-e", minitest_runner_source, test_case.location.path, test_case.id.split(":", 2).last]
      when :test_unit
        [ruby, *load_path_args, "-e", test_unit_runner_source, test_case.location.path, test_case.id.split(":", 2).last]
      else
        raise NotImplementedError, "mutation matrix execution is not implemented for #{framework}"
      end
    end

    def ruby
      RbConfig.ruby
    end

    def load_path_args
      ["-I", @config.fetch("load_path", "lib")]
    end

    def rspec_runner_source
      "require 'rspec/core'; require 'rspec/expectations'; exit RSpec::Core::Runner.run(ARGV)"
    end

    def minitest_runner_source
      <<~'RUBY'
        require File.expand_path(ARGV[0])
        Minitest.seed ||= 0
        klass = Minitest::Runnable.runnables.select { |candidate| candidate < Minitest::Test }.find { |candidate| candidate.runnable_methods.include?(ARGV[1]) }
        exit 1 unless klass
        result = klass.new(ARGV[1]).run
        Minitest::Runnable.runnables.clear
        exit(result.passed? ? 0 : 1)
      RUBY
    end

    def test_unit_runner_source
      <<~'RUBY'
        require "test/unit"
        require "test/unit/testresult"
        require "test/unit/worker-context"
        Test::Unit::AutoRunner.need_auto_run = false
        require File.expand_path(ARGV[0])
        klass = ObjectSpace.each_object(Class).select { |candidate| candidate < Test::Unit::TestCase }.find { |candidate| candidate.public_instance_methods.map(&:to_s).include?(ARGV[1]) }
        exit 1 unless klass
        result = Test::Unit::TestResult.new
        test = klass.new(ARGV[1])
        test.instance_variable_set(:@passed_assertions, [])
        test.run(result) { |_event, *_args| }
        exit(result.passed? ? 0 : 1)
      RUBY
    end

    def run_command(command)
      Open3.popen3(*command) do |stdin, stdout, stderr, wait_thread|
        stdin.close
        stdout_reader = Thread.new { stdout.read }
        stderr_reader = Thread.new { stderr.read }
        return command_status(wait_thread, stdout_reader, stderr_reader) if wait_thread.join(timeout_seconds)

        terminate(wait_thread)
        stdout_reader.kill
        stderr_reader.kill
        :timeout
      end
    end

    def command_status(wait_thread, stdout_reader, stderr_reader)
      stdout_reader.value
      stderr_reader.value
      wait_thread.value.success? ? :passed : :failed
    end

    def terminate(wait_thread)
      Process.kill("TERM", wait_thread.pid)
      return if wait_thread.join(0.2)

      Process.kill("KILL", wait_thread.pid)
    rescue Errno::ESRCH
      nil
    end

    def digest_for(path)
      "sha256:#{Digest::SHA256.file(path).hexdigest}"
    end

    def timeout_seconds
      @config.fetch("timeout", 10).to_f
    end

    def timeout_policy
      @config.fetch("timeout_policy", "killed").to_s
    end

    def neutral_runs
      [@config.fetch("neutral_runs", 2).to_i, 1].max
    end

    def skipped_mutant(mutant)
      {
        "id" => mutant.id,
        "operator" => mutant.operator,
        "location" => { "file" => mutant.path, "line" => mutant.line },
        "diff" => "-#{mutant.original}+#{mutant.replacement}",
        "status" => "skipped",
        "killed_by" => [],
        "executed" => [],
        "timed_out" => [],
        "metadata" => mutant.metadata.merge("timeout_policy" => timeout_policy)
      }
    end

    def mutant_status(killed_by, timed_out)
      return "timeout" if timed_out.any?
      return "killed" if killed_by.any?

      "alive"
    end
  end
end
