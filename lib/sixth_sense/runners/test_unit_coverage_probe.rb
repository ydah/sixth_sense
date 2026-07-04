# frozen_string_literal: true

require "coverage"
require "json"

require_relative "coverage_snapshot"

module SixthSense
  module Runners
    class TestUnitCoverageProbe
      class << self
        def run(test_path, test_name)
          Coverage.start(lines: true, branches: true)
          require "test/unit"
          require "test/unit/testresult"
          require "test/unit/worker-context"
          Test::Unit::AutoRunner.need_auto_run = false
          require File.expand_path(test_path)
          passed = run_test(test_case_classes, test_name)
          result = Coverage.result
          write_snapshot(result)
          exit(passed ? 0 : 1)
        rescue LoadError => error
          warn error.message
          exit(127)
        end

        private

        def run_test(classes, test_name)
          klass = classes.find { |candidate| candidate.public_instance_methods.map(&:to_s).include?(test_name) }
          return false unless klass

          result = Test::Unit::TestResult.new
          test = klass.new(test_name)
          test.instance_variable_set(:@passed_assertions, [])
          test.run(result) { |_event, *_args| }
          result.passed?
        end

        def test_case_classes
          ObjectSpace.each_object(Class).select { |klass| klass < Test::Unit::TestCase }
        end

        def write_snapshot(result)
          File.write(ENV.fetch("SIXTH_SENSE_COVERAGE_OUTPUT"), JSON.generate(CoverageSnapshot.snapshot_for(result)))
        end
      end
    end
  end
end
