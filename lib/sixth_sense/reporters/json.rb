# frozen_string_literal: true

require "json"

module SixthSense
  module Reporters
    class Json
      def render(reports)
        JSON.pretty_generate(
          {
            version: SixthSense::VERSION,
            reports: reports.map(&:to_h)
          }
        )
      end
    end
  end
end
