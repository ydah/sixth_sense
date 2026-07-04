# frozen_string_literal: true

require "open3"

module SixthSense
  class ChangedFiles
    def self.test_files(diff_ref)
      new(diff_ref).test_files
    end

    def initialize(diff_ref)
      @diff_ref = diff_ref
    end

    def test_files
      names = changed_names
      specs = names.select { |path| path.end_with?("_spec.rb") && File.file?(path) }
      inferred_specs = names.flat_map { |path| infer_spec_paths(path) }
      (specs + inferred_specs).uniq.sort
    end

    private

    attr_reader :diff_ref

    def changed_names
      output, status = Open3.capture2("git", "diff", "--name-only", diff_ref)
      return [] unless status.success?

      output.lines.map(&:strip).reject(&:empty?)
    end

    def infer_spec_paths(path)
      return [] unless path.start_with?("lib/", "app/")
      return [] unless path.end_with?(".rb")

      relative = path.sub(%r{\A(?:lib|app)/}, "").sub(/\.rb\z/, "_spec.rb")
      candidates = [File.join("spec", relative)]
      if path.start_with?("app/")
        candidates << File.join("spec", path.sub(%r{\Aapp/}, "").sub(/\.rb\z/, "_spec.rb"))
      end
      candidates.select { |candidate| File.file?(candidate) }
    end
  end
end
