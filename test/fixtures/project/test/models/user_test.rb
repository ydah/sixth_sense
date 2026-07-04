# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../app/models/user"

class UserTest < Minitest::Test
  def test_name
    assert_equal "Ada", User.new.name
  end
end
