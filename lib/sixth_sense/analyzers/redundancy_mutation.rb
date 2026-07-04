# frozen_string_literal: true

require_relative "redundancy_requirement"

module SixthSense
  module Analyzers
    class RedundancyMutation < Analyzer
      include RedundancyRequirement

      analyzer_id "redundancy/mutation_based"
      axis :redundancy
      level 2

      reference authors: "Koochakzadeh, N.; Garousi, V.",
                title: "A Tester-Assisted Methodology for Test Redundancy Detection",
                venue: "Advances in Software Engineering",
                year: 2010,
                doi: "10.1155/2010/932686"
      reference authors: "Yoo, S.; Harman, M.",
                title: "Regression Testing Minimization, Selection and Prioritization: A Survey",
                venue: "STVR",
                year: 2012,
                doi: "10.1002/stvr.430"

      # Paper basis: Koochakzadeh/Garousi 2010 (doi:10.1155/2010/932686)
      # uses mutation kill sets for redundancy; Yoo/Harman 2012
      # (doi:10.1002/stvr.430) surveys minimization/selection tradeoffs.
      def analyze(test_file, context)
        matrix = context.kill_matrix_for(test_file)
        return unmeasured(confidence: :low) unless matrix&.matrix?

        requirements = test_file.test_cases.to_h do |test_case|
          [test_case.id, matrix.kill_requirements_for(test_case.id)]
        end
        analyze_requirements(test_file, requirements, confidence: :high)
      end
    end
  end
end
