# frozen_string_literal: true

module SixthSense
  module Reporters
    class Console
      def render(reports)
        reports.map { |report| render_report(report) }.join("\n\n")
      end

      private

      def render_report(report)
        lines = []
        lines << "#{report.test_file.path} composite=#{format_score(report.composite)} level=#{report.level}"
        report.axis_scores.each do |score|
          lines << "  #{score.axis}: #{format_score(score.value)} confidence=#{score.confidence} measured=#{score.measured?}"
        end
        report.findings.first(10).each do |finding|
          lines << "  #{finding.severity} #{finding.analyzer_id}/#{finding.rule_id} #{finding.location}: #{finding.message}"
        end
        remaining = report.findings.length - 10
        lines << "  ... #{remaining} more finding(s)" if remaining.positive?
        lines.join("\n")
      end

      def format_score(value)
        value.nil? ? "not_measured" : format("%.2f", value)
      end
    end
  end
end
