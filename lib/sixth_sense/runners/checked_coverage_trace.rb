# frozen_string_literal: true

require "json"
require "set"

module SixthSense
  module Runners
    module CheckedCoverageTrace
      module_function

      # Paper basis: Schuler/Zeller 2011 (doi:10.1109/ICST.2011.32).
      # This captures a TracePoint approximation of checked coverage rather
      # than their full VM-level dynamic backward slicing.
      def capture
        executed = Hash.new { |hash, key| hash[key] = Set.new }
        checked = Hash.new { |hash, key| hash[key] = Set.new }
        trace = tracepoint(executed, checked)
        trace.enable
        yield
      ensure
        trace.disable if trace
        write_snapshot(executed, checked) if executed && checked
      end

      # Paper basis: Schuler/Zeller 2011; assertion calls are treated as
      # oracle boundaries, and SUT lines observed inside that boundary are checked.
      def tracepoint(executed, checked)
        TracePoint.new(:line, :call, :c_call, :return, :c_return) do |event|
          case event.event
          when :line
            next unless sut_path?(event.path)

            executed[event.path] << event.lineno
            remember_line(event.path, event.lineno)
            checked[event.path] << event.lineno if assertion_stack.positive?
          when :call, :c_call
            next unless assertion_method?(event.method_id)

            mark_recent_lines(checked)
            self.assertion_stack += 1
          when :return, :c_return
            next unless assertion_method?(event.method_id) && assertion_stack.positive?

            self.assertion_stack -= 1
            clear_recent_lines
          end
        end
      end

      def assertion_method?(method_id)
        name = method_id.to_s
        return true if %w[expect should should_not flunk].include?(name)
        return true if name.start_with?("assert", "refute", "must_", "wont_")

        false
      end

      def sut_path?(path)
        sut_paths.include?(File.expand_path(path))
      end

      def sut_paths
        @sut_paths ||= ENV.fetch("SIXTH_SENSE_SUT_PATHS", "").split(File::PATH_SEPARATOR).map { |path| File.expand_path(path) }.to_set
      end

      def assertion_stack
        Thread.current[:sixth_sense_assertion_stack].to_i
      end

      def assertion_stack=(value)
        Thread.current[:sixth_sense_assertion_stack] = value
      end

      def remember_line(path, line)
        recent_lines << [path, line]
        recent_lines.shift while recent_lines.length > recent_window
      end

      def mark_recent_lines(checked)
        recent_lines.each do |path, line|
          checked[path] << line
        end
      end

      def clear_recent_lines
        Thread.current[:sixth_sense_recent_sut_lines] = []
      end

      def recent_lines
        Thread.current[:sixth_sense_recent_sut_lines] ||= []
      end

      def recent_window
        ENV.fetch("SIXTH_SENSE_CHECKED_WINDOW", "20").to_i
      end

      def write_snapshot(executed, checked)
        File.write(
          ENV.fetch("SIXTH_SENSE_CHECKED_OUTPUT"),
          JSON.generate(
            {
              executed_lines: executed.transform_values(&:to_a),
              checked_lines: checked.transform_values(&:to_a)
            }
          )
        )
      end
    end
  end
end
