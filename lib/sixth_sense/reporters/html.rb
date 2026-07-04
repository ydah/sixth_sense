# frozen_string_literal: true

module SixthSense
  module Reporters
    class Html
      def render(reports)
        <<~HTML
          <!doctype html>
          <html lang="en">
          <head>
            <meta charset="utf-8">
            <title>SixthSense Report</title>
            <style>
              body { font-family: system-ui, sans-serif; margin: 2rem; color: #1f2937; }
              table { border-collapse: collapse; width: 100%; }
              th, td { border: 1px solid #d1d5db; padding: .5rem; text-align: left; }
              th { background: #f3f4f6; }
              .finding { margin: .35rem 0; }
            </style>
          </head>
          <body>
            <h1>SixthSense Report</h1>
            #{summary_table(reports)}
            #{findings(reports)}
          </body>
          </html>
        HTML
      end

      private

      def summary_table(reports)
        rows = reports.map do |report|
          scores = report.axis_scores.to_h { |score| [score.axis, score] }
          "<tr><td>#{escape(report.test_file.path)}</td><td>#{score(scores[:adequacy])}</td><td>#{score(scores[:redundancy])}</td><td>#{score(scores[:quality])}</td><td>#{number(report.composite)}</td></tr>"
        end.join("\n")
        "<table><thead><tr><th>File</th><th>Adequacy</th><th>Redundancy</th><th>Quality</th><th>Composite</th></tr></thead><tbody>#{rows}</tbody></table>"
      end

      def findings(reports)
        body = reports.flat_map(&:findings).map do |finding|
          "<li class=\"finding\"><strong>#{escape(finding.severity)}</strong> #{escape(finding.analyzer_id)}/#{escape(finding.rule_id)} #{escape(finding.location)}: #{escape(finding.message)}</li>"
        end.join("\n")
        "<h2>Findings</h2><ul>#{body}</ul>"
      end

      def score(axis_score)
        return "not measured" unless axis_score&.measured?

        "#{number(axis_score.value)} (#{escape(axis_score.confidence)})"
      end

      def number(value)
        value.nil? ? "not measured" : format("%.2f", value)
      end

      def escape(value)
        value.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
      end
    end
  end
end
