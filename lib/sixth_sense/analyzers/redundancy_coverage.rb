# frozen_string_literal: true

require_relative "redundancy_requirement"

module SixthSense
  module Analyzers
    class RedundancyCoverage < Analyzer
      include RedundancyRequirement

      analyzer_id "redundancy/coverage_based"
      axis :redundancy
      level 1

      reference authors: "Harrold, M. J.; Gupta, R.; Soffa, M. L.",
                title: "A Methodology for Controlling the Size of a Test Suite",
                venue: "ACM TOSEM",
                year: 1993,
                doi: "10.1145/152388.152391"
      reference authors: "Rothermel, G.; Harrold, M. J.; Ostrin, J.; Hong, C.",
                title: "An Empirical Study of the Effects of Minimization on the Fault Detection Capabilities of Test Suites",
                venue: "ICSM",
                year: 1998,
                doi: "10.1109/ICSM.1998.738487"

      # Paper basis: Harrold/Gupta/Soffa 1993 (doi:10.1145/152388.152391)
      # models minimization through requirement coverage; Rothermel et al. 1998
      # (doi:10.1109/ICSM.1998.738487) motivates conservative reporting.
      def analyze(test_file, context)
        coverage = context.coverage_map_for(test_file)
        return unmeasured(confidence: :low) unless coverage

        requirements = test_file.test_cases.to_h do |test_case|
          [test_case.id, coverage.branch_requirements_for(test_case.id)]
        end
        analyze_requirements(test_file, requirements, confidence: :medium)
      end
    end
  end
end
