# frozen_string_literal: true

require "coverage"
require "json"
require "open3"
require "rbconfig"
require "set"
require "stringio"
require "tempfile"

require_relative "../framework_adapter"
require_relative "../mutation_engine"
require_relative "../model"
require_relative "coverage_snapshot"

module SixthSense
  module Runners
    class CoverageRunner
      def initialize(config: {})
        @config = config
      end

      def availability
        return Availability.new(available: false, reason: "Ruby Coverage module is unavailable") unless defined?(Coverage)
        return Availability.new(available: false, reason: "Coverage.start is unavailable") unless Coverage.respond_to?(:start)

        Availability.new(available: true, reason: "Ruby Coverage module is available")
      end

      def run(test_files:, isolation: :process)
        available = availability
        unless available.available?
          raise Error, "coverage runner unavailable: #{available.reason}"
        end

        test_files.to_h do |test_file|
          [test_file.path, run_file(test_file, isolation: isolation)]
        end
      end

      private

      def run_file(test_file, isolation:)
        per_test_lines = {}
        per_test_branches = {}
        all_lines = Hash.new { |hash, key| hash[key] = Set.new }
        all_branches = Hash.new { |hash, key| hash[key] = Set.new }

        test_file.test_cases.each do |test_case|
          next if test_case.metadata[:pending]

          snapshot = isolation == :none ? in_process_snapshot(test_file, test_case) : process_snapshot(test_file, test_case)
          snapshot = filter_snapshot(snapshot, test_file)
          per_test_lines[test_case.id] = snapshot.fetch("lines", {})
          per_test_branches[test_case.id] = snapshot.fetch("branches", {})
          merge_requirements(all_lines, per_test_lines[test_case.id])
          merge_requirements(all_branches, per_test_branches[test_case.id])
          merge_requirements(all_lines, snapshot.fetch("executable_lines", {}))
          merge_requirements(all_branches, snapshot.fetch("executable_branches", {}))
        end

        Model::CoverageMap.new(
          per_test_lines: deep_sets(per_test_lines),
          per_test_branches: deep_sets(per_test_branches),
          total_lines: all_lines.transform_values(&:to_a),
          total_branches: all_branches.transform_values(&:to_a)
        )
      end

      def empty_coverage_map
        Model::CoverageMap.new(
          per_test_lines: {},
          per_test_branches: {},
          total_lines: {},
          total_branches: {}
        )
      end

      def process_snapshot(test_file, test_case)
        Tempfile.create(["sixth_sense_coverage", ".json"]) do |file|
          file.close
          command = coverage_command(test_file, test_case)
          env = { "SIXTH_SENSE_COVERAGE_OUTPUT" => file.path }
          _stdout, stderr, status = Open3.capture3(env, *command)
          raise Error, "coverage run failed for #{test_case.id}: #{stderr}" unless status.success?

          JSON.parse(File.read(file.path))
        end
      end

      def coverage_command(test_file, test_case)
        custom_command = adapter_for(test_file)&.coverage_test_command(test_case: test_case, config: @config)
        return custom_command if custom_command

        case test_file.framework
        when :rspec
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/rspec_coverage_probe",
            "-e",
            "SixthSense::Runners::RSpecCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.location.line.to_s
          ]
        when :minitest
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/minitest_coverage_probe",
            "-e",
            "SixthSense::Runners::MinitestCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.id.split(":", 2).last
          ]
        when :test_unit
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/test_unit_coverage_probe",
            "-e",
            "SixthSense::Runners::TestUnitCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.id.split(":", 2).last
          ]
        else
          raise NotImplementedError, "coverage is not implemented for #{test_file.framework}"
        end
      end

      def in_process_snapshot(test_file, test_case)
        load_paths.each { |path| $LOAD_PATH.unshift(path) unless $LOAD_PATH.include?(path) }
        Coverage.start(lines: true, branches: true)
        passed = run_in_process(test_file, test_case)
        result = Coverage.result
        raise Error, "in-process coverage run failed for #{test_case.id}" unless passed

        CoverageSnapshot.snapshot_for(result)
      end

      def run_in_process(test_file, test_case)
        case test_file.framework
        when :rspec then run_rspec_in_process(test_case)
        when :minitest then run_minitest_in_process(test_case)
        when :test_unit then run_test_unit_in_process(test_case)
        else
          raise NotImplementedError, "coverage is not implemented for #{test_file.framework}"
        end
      end

      def run_rspec_in_process(test_case)
        require "rspec/core"
        require "rspec/expectations"

        RSpec::Core::Runner.run(["--options", File::NULL, "#{test_case.location.path}:#{test_case.location.line}"], StringIO.new, StringIO.new).zero?
      end

      def run_minitest_in_process(test_case)
        require File.expand_path(test_case.location.path)
        Minitest.run(["--name", "/\\A#{Regexp.escape(test_case.id.split(":", 2).last)}\\z/"])
      end

      def run_test_unit_in_process(test_case)
        require "test/unit"
        require "test/unit/testresult"
        require "test/unit/worker-context"
        Test::Unit::AutoRunner.need_auto_run = false
        require File.expand_path(test_case.location.path)
        klass = test_unit_class_for(test_case.id.split(":", 2).last)
        return false unless klass

        result = Test::Unit::TestResult.new
        test = klass.new(test_case.id.split(":", 2).last)
        test.instance_variable_set(:@passed_assertions, [])
        test.run(result) { |_event, *_args| }
        result.passed?
      end

      def test_unit_classes
        ObjectSpace.each_object(Class).select { |klass| klass < Test::Unit::TestCase }
      end

      def test_unit_class_for(test_name)
        test_unit_classes.find { |candidate| candidate.public_instance_methods.map(&:to_s).include?(test_name) }
      end

      def filter_snapshot(snapshot, test_file)
        allowed = test_file.sut_candidates.map { |unit| File.expand_path(unit.path) }.to_set
        return snapshot if allowed.empty?

        snapshot.transform_values do |requirements|
          next requirements unless requirements.is_a?(Hash)

          requirements.select { |path, _items| allowed.include?(File.expand_path(path)) }
        end
      end

      def load_paths
        configured = Array(@config.fetch("load_path", "lib"))
        (configured + [File.expand_path("../..", __dir__)]).uniq
      end

      def adapter_for(test_file)
        FrameworkAdapter.for_path(test_file.path)&.new
      end

      def merge_requirements(target, requirements)
        requirements.each do |path, items|
          target[path].merge(items)
        end
      end

      def deep_sets(hash)
        hash.transform_values do |requirements|
          requirements.transform_values { |items| items.to_set }
        end
      end
    end
  end
end
