# frozen_string_literal: true

module SixthSense
  SourceLocation = Struct.new(:path, :line, :column, keyword_init: true) do
    def to_h
      {
        path: path,
        line: line,
        column: column
      }
    end

    def to_s
      return path.to_s unless line

      [path, line, column].compact.join(":")
    end
  end
end
