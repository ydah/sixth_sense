# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class QualityAssertionDensity < Analyzer
      analyzer_id "quality/assertion_density"
      axis :quality
      level 0

      reference authors: "Kudrjavets, G.; Nagappan, N.; Ball, T.",
                title: "Assessing the Relationship between Software Assertions and Faults",
                venue: "ISSRE",
                year: 2006,
                doi: "10.1109/ISSRE.2006.14"

      # Paper basis: Kudrjavets/Nagappan/Ball 2006
      # (doi:10.1109/ISSRE.2006.14) links assertion density with fault outcomes.
      def analyze(test_file, context)
        executable_loc = [test_file.executable_loc, 1].max
        density = test_file.assertions.length.to_f / executable_loc
        density_min = context.config_fetch(:quality, :assertion_density_min, default: 0.05)
        return result(score: 100.0, findings: [], confidence: :high) if density >= density_min

        penalty = (1.0 - (density / density_min)) * 10.0
        findings = [
          finding(
            rule_id: "low_assertion_density",
            severity: :warning,
            location: test_file.test_cases.first&.location,
            message: "Assertion density is #{density.round(3)} per executable test line.",
            suggestion: "Add explicit expectations for the behavior this file exercises."
          )
        ]

        result(score: (100.0 - penalty).round(2), findings: findings, confidence: :high)
      end
    end
  end
end
