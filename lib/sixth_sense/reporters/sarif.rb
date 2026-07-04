# frozen_string_literal: true

require "json"

module SixthSense
  module Reporters
    class Sarif
      def render(reports)
        JSON.pretty_generate(
          {
            version: "2.1.0",
            runs: [
              {
                tool: {
                  driver: {
                    name: "sixth_sense",
                    informationUri: "https://github.com/ydah/sixth_sense",
                    rules: rules_for(reports)
                  }
                },
                results: results_for(reports)
              }
            ]
          }
        )
      end

      private

      def rules_for(reports)
        reports.flat_map(&:findings).uniq { |finding| rule_id(finding) }.map do |finding|
          {
            id: rule_id(finding),
            name: finding.rule_id,
            shortDescription: { text: finding.message }
          }
        end
      end

      def results_for(reports)
        reports.flat_map(&:findings).map do |finding|
          {
            ruleId: rule_id(finding),
            level: sarif_level(finding.severity),
            message: { text: finding.message },
            locations: [location_for(finding)]
          }
        end
      end

      def location_for(finding)
        location = finding.location
        {
          physicalLocation: {
            artifactLocation: { uri: location&.path.to_s },
            region: {
              startLine: location&.line || 1,
              startColumn: location&.column || 1
            }
          }
        }
      end

      def rule_id(finding)
        "#{finding.analyzer_id}:#{finding.rule_id}"
      end

      def sarif_level(severity)
        case severity
        when :error, "error" then "error"
        when :warning, "warning" then "warning"
        else "note"
        end
      end
    end
  end
end
