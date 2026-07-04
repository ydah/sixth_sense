# frozen_string_literal: true

require_relative "../analyzer"
require_relative "../source_location"

module SixthSense
  module Analyzers
    class AdequacyCheckedCoverage < Analyzer
      analyzer_id "adequacy/checked_coverage"
      axis :adequacy
      level 1

      reference authors: "Schuler, D.; Zeller, A.",
                title: "Assessing Oracle Quality with Checked Coverage",
                venue: "ICST",
                year: 2011,
                doi: "10.1109/ICST.2011.32"

      # Paper basis: Schuler/Zeller 2011 (doi:10.1109/ICST.2011.32)
      # defines checked coverage as executed code associated with an oracle.
      def analyze(test_file, context)
        checked = context.checked_coverage_map_for(test_file)
        return unmeasured(confidence: :low) unless checked&.checked_ratio

        findings = checked.unchecked_lines.first(10).map do |path, line|
          finding(
            rule_id: "unchecked_executed_line",
            severity: :info,
            location: SourceLocation.new(path: path, line: line, column: 1),
            message: "Executed line was not associated with an assertion subject.",
            suggestion: "Add an assertion that observes this behavior if it is semantically important."
          )
        end

        result(score: (checked.checked_ratio * 100.0).round(2), findings: findings, confidence: :medium)
      end
    end
  end
end
