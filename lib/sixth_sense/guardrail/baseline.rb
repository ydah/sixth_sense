# frozen_string_literal: true

require "digest"
require "json"
require "time"

module SixthSense
  module Guardrail
    class Baseline
      DEFAULT_PATH = ".sixth_sense_baseline.json"

      attr_reader :path, :data

      def self.load(path = DEFAULT_PATH)
        data = File.file?(path) ? JSON.parse(File.read(path)) : empty_data
        new(path: path, data: data)
      end

      def self.empty_data
        {
          "version" => 1,
          "generated_at" => nil,
          "level" => 0,
          "files" => {}
        }
      end

      def initialize(path:, data:)
        @path = path
        @data = data
      end

      def violations(reports, current_level:, tolerance:)
        return [] if current_level < data.fetch("level", 0).to_i

        reports.flat_map do |report|
          baseline_file = data.fetch("files", {})[report.test_file.path]
          next [] unless baseline_file
          next [] if baseline_file["digest"] == digest_for(report.test_file)

          report.axis_scores.filter_map do |score|
            next unless score.measured?

            baseline_value = baseline_file[score.axis.to_s]
            next unless baseline_value
            next unless score.value < baseline_value.to_f - tolerance

            {
              path: report.test_file.path,
              axis: score.axis,
              current: score.value,
              baseline: baseline_value.to_f,
              tolerance: tolerance
            }
          end
        end
      end

      def warnings(reports, current_level:, tolerance:)
        return [] if current_level < data.fetch("level", 0).to_i

        reports.flat_map do |report|
          baseline_file = data.fetch("files", {})[report.test_file.path]
          next [] unless baseline_file
          next [] unless baseline_file["digest"] == digest_for(report.test_file)

          report.axis_scores.filter_map do |score|
            next unless score.measured?

            baseline_value = baseline_file[score.axis.to_s]
            next unless baseline_value
            next unless (score.value - baseline_value.to_f).abs > tolerance

            {
              type: :flaky_measurement,
              path: report.test_file.path,
              axis: score.axis,
              current: score.value,
              baseline: baseline_value.to_f,
              tolerance: tolerance
            }
          end
        end
      end

      def update(reports, level:, force: false)
        return self if !force && data.fetch("level", 0).to_i > level

        next_data = self.class.empty_data
        next_data["generated_at"] = Time.now.utc.iso8601
        next_data["level"] = level
        reports.each do |report|
          existing = data.fetch("files", {})[report.test_file.path] || {}
          next_data["files"][report.test_file.path] = updated_entry(report, existing, force: force)
        end
        @data = next_data
      end

      def write
        File.write(path, JSON.pretty_generate(data) + "\n")
      end

      def digest_for(test_file)
        digest = Digest::SHA256.new
        ([test_file.path] + test_file.sut_candidates.map(&:path)).uniq.each do |path|
          next unless File.file?(path)

          digest.update(path)
          digest.update(File.binread(path))
        end
        "sha256:#{digest.hexdigest}"
      end

      private

      def updated_entry(report, existing, force:)
        entry = {
          "digest" => digest_for(report.test_file)
        }
        report.axis_scores.each do |score|
          next unless score.measured?

          old_value = existing[score.axis.to_s]
          entry[score.axis.to_s] = if old_value && !force
                                     [old_value.to_f, score.value].max.round(2)
                                   else
                                     score.value.round(2)
                                   end
        end
        entry
      end

    end
  end
end
