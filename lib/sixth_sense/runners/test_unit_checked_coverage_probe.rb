# frozen_string_literal: true

require_relative "checked_coverage_trace"

module SixthSense
  module Runners
    class TestUnitCheckedCoverageProbe
      class << self
        def run(test_path, test_name)
          status = CheckedCoverageTrace.capture do
            require "test/unit"
            require "test/unit/testresult"
            require "test/unit/worker-context"
            Test::Unit::AutoRunner.need_auto_run = false
            require File.expand_path(test_path)
            run_test(test_case_classes, test_name) ? 0 : 1
          end
          exit(status)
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
      end
    end
  end
end
