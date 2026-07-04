# frozen_string_literal: true

require_relative "result"

module SixthSense
  AnalyzerResult = Struct.new(:analyzer_id, :axis, :score, :confidence, :findings, :measured, keyword_init: true) do
    def measured?
      measured != false && !score.nil?
    end
  end

  class Analyzer
    class << self
      def inherited(subclass)
        super
        SixthSense.register_analyzer(subclass)
      end

      def analyzer_id(id = nil)
        return @analyzer_id unless id

        @analyzer_id = id
      end

      def axis(value = nil)
        return @axis unless value

        @axis = value
      end

      def level(value = nil)
        return @level unless value

        @level = value
      end

      def reference(authors:, title:, venue:, year:, doi: nil)
        references << Result::Reference.new(
          authors: authors,
          title: title,
          venue: venue,
          year: year,
          doi: doi
        )
      end

      def references
        @references ||= []
      end
    end

    def analyze(_test_file, _context)
      raise NotImplementedError
    end

    private

    def result(score:, findings:, confidence:, measured: true)
      AnalyzerResult.new(
        analyzer_id: self.class.analyzer_id,
        axis: self.class.axis,
        score: score,
        confidence: confidence,
        findings: findings,
        measured: measured
      )
    end

    def unmeasured(confidence: :low, findings: [])
      result(score: nil, findings: findings, confidence: confidence, measured: false)
    end

    def finding(rule_id:, severity:, location:, message:, suggestion: nil)
      Result::Finding.new(
        analyzer_id: self.class.analyzer_id,
        rule_id: rule_id,
        severity: severity,
        location: location,
        message: message,
        references: self.class.references,
        suggestion: suggestion
      )
    end
  end
end
