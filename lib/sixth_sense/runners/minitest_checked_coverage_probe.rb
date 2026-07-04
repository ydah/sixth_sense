# frozen_string_literal: true

require_relative "checked_coverage_trace"

module SixthSense
  module Runners
    class MinitestCheckedCoverageProbe
      class << self
        def run(test_path, test_name)
          status = CheckedCoverageTrace.capture do
            require File.expand_path(test_path)
            passed = run_test(test_name)
            clear_minitest_runnables
            passed ? 0 : 1
          end
          exit(status)
        rescue LoadError => error
          warn error.message
          exit(127)
        end

        private

        def run_test(test_name)
          Minitest.seed ||= 0
          klass = minitest_classes.find { |candidate| candidate.runnable_methods.include?(test_name) }
          return false unless klass

          klass.new(test_name).run.passed?
        end

        def minitest_classes
          Minitest::Runnable.runnables.select { |candidate| candidate < Minitest::Test }
        end

        def clear_minitest_runnables
          Minitest::Runnable.runnables.clear
        end
      end
    end
  end
end
