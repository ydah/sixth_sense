# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class QualityFlakiness < Analyzer
      analyzer_id "quality/flakiness"
      axis :quality
      level 0

      reference authors: "Luo, Q.; Hariri, F.; Eloussi, L.; Marinov, D.",
                title: "An Empirical Analysis of Flaky Tests",
                venue: "FSE",
                year: 2014,
                doi: "10.1145/2635868.2635920"

      # Paper basis: Luo et al. 2014 (doi:10.1145/2635868.2635920) categorizes
      # flaky-test causes; this analyzer flags static triggers from those classes.
      def analyze(test_file, _context)
        findings = test_file.test_cases.filter_map { |test_case| flaky_finding(test_case) }
        score = [100.0 - (20.0 * findings.length), 0.0].max

        result(score: score.round(2), findings: findings, confidence: :high)
      end

      private

      def flaky_finding(test_case)
        rule = rule_for(test_case.body)
        return unless rule

        finding(
          rule_id: rule,
          severity: :warning,
          location: test_case.location,
          message: "Example contains a common flaky-test trigger: #{rule}.",
          suggestion: "Replace timing, wall-clock, or global-order dependency with deterministic test control."
        )
      end

      # Paper basis: Luo et al. 2014 identifies sleep, wall-clock time, and
      # order/randomness dependencies as common flaky-test causes.
      def rule_for(body)
        return "sleepy_test" if body.match?(/\bsleep(?:\s|\()/)
        return "wall_clock_time" if body.match?(/\b(Time\.now|Date\.today|DateTime\.now)\b/)
        return "order_dependency" if body.match?(/\b(RSpec\.configuration\.order|config\.order|rand\()/)

        nil
      end
    end
  end
end
