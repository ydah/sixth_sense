# frozen_string_literal: true

require "yaml"

module SixthSense
  class Config
    DEFAULT = {
      "guardrail" => {
        "fail_under" => {},
        "require_level" => 0,
        "ratchet" => false,
        "tolerance" => 1.0,
        "diff_only" => false,
        "diff_ref" => "origin/main"
      },
      "quality" => {
        "assertion_roulette_threshold" => 3,
        "assertion_density_min" => 0.05,
        "smell_cap" => 5
      },
      "adequacy" => {
        "coverage_transform" => "raw",
        "coverage_gamma" => 0.5
      },
      "coverage" => {
        "enabled" => true,
        "load_path" => "lib",
        "checked_mode" => "windowed",
        "checked_window" => 20
      },
      "mutation" => {
        "engine" => "mutant",
        "mode" => "score",
        "score_engine" => "auto",
        "version_requirement" => ">= 0",
        "timeout" => 10,
        "timeout_policy" => "killed",
        "jobs" => "auto",
        "cache_dir" => ".sixth_sense_cache/kill_matrix",
        "neutral_runs" => 2,
        "max_mutants" => 500,
        "equivalent_threshold" => 0.2,
        "operators" => {
          "exclude" => []
        }
      }
    }.freeze

    attr_reader :data

    def self.load(path = ".sixth_sense.yml")
      file_data = File.file?(path) ? YAML.load_file(path) : {}
      new(deep_merge(DEFAULT, file_data || {}))
    end

    def self.deep_merge(left, right)
      merged = deep_dup(left)
      right.each do |key, value|
        merged[key] = if merged[key].is_a?(Hash) && value.is_a?(Hash)
                        deep_merge(merged[key], value)
                      else
                        deep_dup(value)
                      end
      end
      merged
    end

    def self.deep_dup(value)
      case value
      when Hash
        value.each_with_object({}) { |(key, nested), copy| copy[key] = deep_dup(nested) }
      when Array
        value.map { |nested| deep_dup(nested) }
      else
        value
      end
    end

    def initialize(data = DEFAULT)
      @data = data
    end

    def fetch(*keys, default: nil)
      keys.reduce(data) do |current, key|
        break default unless current.respond_to?(:fetch)

        current.fetch(key.to_s) { current.fetch(key.to_sym, default) }
      end
    end
  end
end
