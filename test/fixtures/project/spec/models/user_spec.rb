# frozen_string_literal: true

require_relative "../../app/models/user"

RSpec.describe User do
  let(:user) { User.new }
  before do
    @unused_fixture = "not used"
  end

  it "checks identity" do
    expect(user.name).to eq("Ada")
    expect(user.age).to eq(42)
    expect(user.age).to eq(42)
  end

  it "uses a fixture directly" do
    payload = File.read(File.expand_path("../../fixtures/user.json", __dir__))
    expect(payload.to_s.strip).to eq("Ada")
  end

  xit "documents future behavior"
end
