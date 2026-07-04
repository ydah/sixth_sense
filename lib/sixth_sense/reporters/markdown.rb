# frozen_string_literal: true

module SixthSense
  module Reporters
    class Markdown
      def render(reports)
        lines = ["| Test file | Adequacy | Redundancy | Quality | Composite |", "|---|---:|---:|---:|---:|"]
        reports.each do |report|
          axes = report.axis_scores.to_h { |score| [score.axis, score] }
          lines << [
            report.test_file.path,
            score_cell(axes[:adequacy]),
            score_cell(axes[:redundancy]),
            score_cell(axes[:quality]),
            numeric(report.composite)
          ].join(" | ").prepend("| ").concat(" |")
        end
        lines.join("\n")
      end

      private

      def score_cell(score)
        return "not measured" unless score&.measured?

        "#{numeric(score.value)} (#{score.confidence})"
      end

      def numeric(value)
        value.nil? ? "not measured" : format("%.2f", value)
      end
    end
  end
end
