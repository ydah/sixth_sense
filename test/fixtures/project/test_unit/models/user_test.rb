# frozen_string_literal: true

require "test/unit"
require_relative "../../app/models/user"

class UserTestUnit < Test::Unit::TestCase
  def test_name
    assert_equal "Ada", User.new.name
  end
end
