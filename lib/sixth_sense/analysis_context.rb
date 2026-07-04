# frozen_string_literal: true

module SixthSense
  class AnalysisContext
    attr_reader :config, :coverage_maps, :checked_coverage_maps, :kill_matrices, :warnings

    def initialize(config: {}, coverage_maps: {}, checked_coverage_maps: {}, kill_matrices: {}, warnings: [])
      @config = config
      @coverage_maps = coverage_maps
      @checked_coverage_maps = checked_coverage_maps
      @kill_matrices = kill_matrices
      @warnings = warnings
    end

    def coverage_map_for(test_file)
      coverage_maps[test_file.path]
    end

    def checked_coverage_map_for(test_file)
      checked_coverage_maps[test_file.path]
    end

    def kill_matrix_for(test_file)
      kill_matrices[test_file.path]
    end

    def config_fetch(*keys, default: nil)
      keys.reduce(config) do |current, key|
        break default unless current.respond_to?(:fetch)

        current.fetch(key.to_s) { current.fetch(key.to_sym, default) }
      end
    end
  end
end
