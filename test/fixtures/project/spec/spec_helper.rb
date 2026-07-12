# frozen_string_literal: true

require "coverage"

require_relative "../app/models/user"

# Simulate a project coverage tool that consumes the final result at exit.
at_exit { Coverage.result } if ENV["SIXTH_SENSE_COVERAGE_OUTPUT"]
