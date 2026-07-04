# frozen_string_literal: true

require "digest"

require_relative "model"
require_relative "mutation_cache"

module SixthSense
  class MutationScoreCacheWriter
    def initialize(cache:)
      @cache = cache
    end

    def write(plan, stdout:, stderr:)
      score = parse_mutation_score([stdout, stderr].join("\n"))
      return false unless score

      write_score(plan, score)
    end

    def write_score(plan, score)
      mutation_cache = MutationCache.new(root: @cache)
      plan.test_files.each do |test_file|
        mutation_cache.write(test_file_model(test_file), payload(plan, score))
      end
      true
    end

    private

    def payload(plan, score)
      {
        "version" => 1,
        "engine" => "mutant",
        "mode" => "score",
        "summary" => { "mutation_score" => score },
        "metadata" => { "warnings" => ["score mode cache contains adequacy data only"] },
        "subjects" => plan.source_units.map { |unit| subject_payload(unit) }
      }
    end

    def subject_payload(unit)
      {
        "expression" => Array(unit[:constants] || unit["constants"]).first.to_s,
        "source_digest" => source_digest(unit),
        "mutants" => []
      }
    end

    def parse_mutation_score(output)
      percentage = output[/mutation\s+score:\s*([0-9]+(?:\.[0-9]+)?)%/i, 1] ||
                   output[/score:\s*([0-9]+(?:\.[0-9]+)?)%/i, 1]
      return percentage.to_f / 100.0 if percentage

      counts = output.match(/(?<killed>\d+)\s+killed.*?(?<total>\d+)\s+(?:total|mutations?)/im)
      return unless counts

      total = counts[:total].to_i
      return if total.zero?

      counts[:killed].to_i.to_f / total
    end

    def source_digest(unit)
      path = unit[:path] || unit["path"]
      return nil unless path && File.file?(path)

      "sha256:#{Digest::SHA256.file(path).hexdigest}"
    end

    def test_file_model(path)
      Model::TestFile.new(path: path, framework: :rspec, test_cases: [], sut_candidates: [])
    end
  end
end
