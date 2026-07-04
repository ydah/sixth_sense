# frozen_string_literal: true

require "fileutils"
require "json"
require "set"

require_relative "model"
require_relative "source_location"

module SixthSense
  class MutationCache
    DEFAULT_ROOT = ".sixth_sense_cache/kill_matrix"

    def initialize(root: DEFAULT_ROOT)
      @root = root
    end

    def load(test_file)
      path = path_for(test_file.path)
      return nil unless File.file?(path)

      build_matrix(JSON.parse(File.read(path)), test_file)
    end

    def write(test_file, payload)
      FileUtils.mkdir_p(@root)
      File.write(path_for(test_file.path), JSON.pretty_generate(payload) + "\n")
    end

    def path_for(test_file_path)
      File.join(@root, "#{test_file_path.gsub(%r{[^A-Za-z0-9]+}, "_").gsub(/\A_+|_+\z/, "")}.json")
    end

    private

    def build_matrix(payload, test_file)
      equivalent_ids = equivalent_annotations(test_file)
      mutants = []
      kills = Hash.new { |hash, key| hash[key] = Set.new }

      payload.fetch("subjects", []).each do |subject|
        subject.fetch("mutants", []).each do |entry|
          status = equivalent_ids.include?(entry.fetch("id")) ? :equivalent : entry.fetch("status", "alive").to_sym
          mutant = Model::Mutant.new(
            id: entry.fetch("id"),
            operator: entry["operator"],
            location: location_for(entry["location"]),
            status: status,
            diff: entry["diff"],
            killing_hint: entry["killing_hint"],
            metadata: metadata_for(entry, payload)
          )
          mutants << mutant
          Array(entry["killed_by"]).each { |test_case_id| kills[test_case_id] << mutant.id }
        end
      end

      Model::KillMatrix.new(mutants: mutants, kills: kills, metadata: matrix_metadata(payload))
    end

    def location_for(payload)
      return nil unless payload

      SourceLocation.new(path: payload["file"], line: payload["line"], column: payload["column"] || 1)
    end

    def equivalent_annotations(test_file)
      test_file.sut_candidates.flat_map do |unit|
        next [] unless File.file?(unit.path)

        File.read(unit.path).scan(/#\s*sixth_sense:equivalent\s+([A-Za-z0-9_.:-]+)/).flatten
      end.to_set
    end

    def metadata_for(entry, payload)
      (entry["metadata"] || {}).merge(
        "timeout_policy" => payload.dig("metadata", "timeout_policy") || "killed",
        "timed_out" => Array(entry["timed_out"])
      )
    end

    def matrix_metadata(payload)
      {
        "engine" => payload["engine"],
        "mode" => payload["mode"] || "matrix",
        "summary" => payload["summary"] || {},
        "sampling" => payload.dig("metadata", "sampling") || {},
        "timeout_policy" => payload.dig("metadata", "timeout_policy") || "killed",
        "warnings" => payload.dig("metadata", "warnings") || []
      }
    end
  end
end
