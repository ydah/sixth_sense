# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class AdequacyCoverage < Analyzer
      analyzer_id "adequacy/coverage"
      axis :adequacy
      level 1

      reference authors: "Zhu, H.; Hall, P. A. V.; May, J. H. R.",
                title: "Software Unit Test Coverage and Adequacy",
                venue: "ACM Computing Surveys",
                year: 1997,
                doi: "10.1145/267580.267590"
      reference authors: "Inozemtseva, L.; Holmes, R.",
                title: "Coverage Is Not Strongly Correlated with Test Suite Effectiveness",
                venue: "ICSE",
                year: 2014,
                doi: "10.1145/2568225.2568271"

      # Paper basis: Zhu/Hall/May 1997 (doi:10.1145/267580.267590)
      # surveys coverage adequacy criteria; branch coverage is preferred when present.
      def analyze(test_file, context)
        coverage = context.coverage_map_for(test_file)
        return unmeasured(confidence: :low) unless coverage

        branch_ratio = coverage.branch_coverage_ratio
        line_ratio = coverage.line_coverage_ratio
        ratio = branch_ratio || line_ratio
        return unmeasured(confidence: :low) unless ratio

        score = (score_ratio(ratio, context) * 100.0).round(2)
        confidence = branch_ratio ? :medium : :low
        findings = []
        if ratio < 0.8
          findings << finding(
            rule_id: "low_coverage",
            severity: :warning,
            location: test_file.test_cases.first&.location,
            message: "Coverage ratio is #{(ratio * 100).round(1)}%.",
            suggestion: "Add tests for unexecuted branches before relying on adequacy scores."
          )
        end

        result(score: score, findings: findings, confidence: confidence)
      end

      private

      # Paper basis: Inozemtseva/Holmes 2014 (doi:10.1145/2568225.2568271)
      # motivates calibrated mode; raw mode keeps the paper-exact coverage ratio.
      def score_ratio(ratio, context)
        transform = context.config_fetch(:adequacy, :coverage_transform, default: "raw").to_s
        return ratio unless transform == "calibrated"

        gamma = context.config_fetch(:adequacy, :coverage_gamma, default: 0.5).to_f
        1.0 - ((1.0 - ratio)**gamma)
      end
    end
  end
end
