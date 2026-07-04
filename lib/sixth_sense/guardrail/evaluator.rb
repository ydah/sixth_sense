# frozen_string_literal: true

require_relative "baseline"

module SixthSense
  module Guardrail
    Evaluation = Struct.new(:passed, :violations, :baseline_violations, :warnings, keyword_init: true) do
      def passed?
        passed
      end
    end

    class Evaluator
      def initialize(config:, baseline: Baseline.load)
        @config = config
        @baseline = baseline
      end

      def evaluate(reports, level:)
        threshold_violations = threshold_violations(reports, level: level)
        tolerance = @config.fetch(:guardrail, :tolerance, default: 1.0).to_f
        baseline_violations = ratchet? ? @baseline.violations(reports, current_level: level, tolerance: tolerance) : []
        warnings = ratchet? ? @baseline.warnings(reports, current_level: level, tolerance: tolerance) : []

        Evaluation.new(
          passed: threshold_violations.empty? && baseline_violations.empty?,
          violations: threshold_violations,
          baseline_violations: baseline_violations,
          warnings: warnings
        )
      end

      private

      def threshold_violations(reports, level:)
        require_level = @config.fetch(:guardrail, :require_level, default: 0).to_i
        level_violation = if level < require_level
                            [{ type: :level, current: level, required: require_level }]
                          else
                            []
                          end

        fail_under = @config.fetch(:guardrail, :fail_under, default: {})
        score_violations = reports.flat_map do |report|
          report.axis_scores.filter_map do |score|
            threshold = fail_under[score.axis.to_s] || fail_under[score.axis]
            next unless threshold
            next unless !score.measured? || score.value < threshold.to_f

            {
              type: :threshold,
              path: report.test_file.path,
              axis: score.axis,
              current: score.value,
              threshold: threshold.to_f,
              measured: score.measured?
            }
          end
        end

        level_violation + score_violations
      end

      def ratchet?
        @config.fetch(:guardrail, :ratchet, default: false)
      end
    end
  end
end
