# frozen_string_literal: true

require "coverage"
require "json"

require_relative "coverage_snapshot"

module SixthSense
  module Runners
    class MinitestCoverageProbe
      class << self
        def run(test_path, test_name)
          Coverage.start(lines: true, branches: true)
          require File.expand_path(test_path)
          passed = run_test(test_name)
          clear_minitest_runnables
          result = Coverage.result
          write_snapshot(result)
          exit(passed ? 0 : 1)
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

        def write_snapshot(result)
          File.write(ENV.fetch("SIXTH_SENSE_COVERAGE_OUTPUT"), JSON.generate(CoverageSnapshot.snapshot_for(result)))
        end
      end
    end
  end
end
