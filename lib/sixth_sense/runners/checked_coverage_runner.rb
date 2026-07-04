# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tempfile"

require_relative "../framework_adapter"
require_relative "../model"

module SixthSense
  module Runners
    class CheckedCoverageRunner
      def initialize(config: {})
        @config = config
      end

      def run(test_files:)
        test_files.to_h do |test_file|
          [test_file.path, run_file(test_file)]
        end
      end

      private

      def run_file(test_file)
        return fallback_empty unless checked_coverage_supported?(test_file)

        per_test_checked = {}
        executed = Hash.new { |hash, key| hash[key] = [] }
        test_file.test_cases.each do |test_case|
          next if test_case.metadata[:pending]

          snapshot = process_snapshot(test_file, test_case)
          per_test_checked[test_case.id] = snapshot.fetch("checked_lines", {})
          snapshot.fetch("executed_lines", {}).each do |path, lines|
            executed[path] |= lines
          end
        end

        Model::CheckedCoverageMap.new(
          per_test_checked_lines: per_test_checked,
          executed_lines: executed
        )
      end

      def fallback_empty
        Model::CheckedCoverageMap.new(per_test_checked_lines: {}, executed_lines: {})
      end

      def process_snapshot(test_file, test_case)
        Tempfile.create(["sixth_sense_checked", ".json"]) do |file|
          file.close
          env = {
            "SIXTH_SENSE_CHECKED_OUTPUT" => file.path,
            "SIXTH_SENSE_SUT_PATHS" => test_file.sut_candidates.map { |unit| File.expand_path(unit.path) }.join(File::PATH_SEPARATOR),
            "SIXTH_SENSE_CHECKED_WINDOW" => checked_window.to_s
          }
          command = checked_coverage_command(test_file, test_case)
          _stdout, stderr, status = Open3.capture3(env, *command)
          raise Error, "checked coverage run failed for #{test_case.id}: #{stderr}" unless status.success?

          JSON.parse(File.read(file.path))
        end
      end

      def checked_coverage_command(test_file, test_case)
        custom_command = adapter_for(test_file)&.checked_coverage_test_command(test_case: test_case, config: @config)
        return custom_command if custom_command

        case test_file.framework
        when :rspec
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/rspec_checked_coverage_probe",
            "-e",
            "SixthSense::Runners::RSpecCheckedCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.location.line.to_s
          ]
        when :minitest
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/minitest_checked_coverage_probe",
            "-e",
            "SixthSense::Runners::MinitestCheckedCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.id.split(":", 2).last
          ]
        when :test_unit
          [
            RbConfig.ruby,
            *load_paths.flat_map { |path| ["-I", path] },
            "-rsixth_sense/runners/test_unit_checked_coverage_probe",
            "-e",
            "SixthSense::Runners::TestUnitCheckedCoverageProbe.run(ARGV[0], ARGV[1])",
            test_case.location.path,
            test_case.id.split(":", 2).last
          ]
        else
          raise NotImplementedError, "checked coverage is not implemented for #{test_file.framework}"
        end
      end

      def checked_coverage_supported?(test_file)
        return true if %i[rspec minitest test_unit].include?(test_file.framework)

        adapter = adapter_for(test_file)
        adapter && adapter.method(:checked_coverage_test_command).owner != FrameworkAdapter
      end

      def load_paths
        configured = Array(@config.fetch("load_path", "lib"))
        (configured + [File.expand_path("../..", __dir__)]).uniq
      end

      def checked_window
        return 0 if @config.fetch("checked_mode", "windowed").to_s == "strict"

        [@config.fetch("checked_window", 20).to_i, 0].max
      end

      def adapter_for(test_file)
        FrameworkAdapter.for_path(test_file.path)&.new
      end
    end
  end
end
