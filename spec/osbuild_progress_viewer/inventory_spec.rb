# frozen_string_literal: true

require "osbuild_progress_viewer/cli"

RSpec.describe OsbuildProgressViewer::Inventory do
  def names(data) = described_class.new(data).names

  it "finds the builder group nested below other groups" do
    data = { "all" => { "children" => {
      "other" => { "hosts" => { "web" => nil } },
      "lab" => { "children" => { "rack" => "not a group",
                                 "builders" => { "children" => { "builder" => { "hosts" => { "deep" => nil } } } } } }
    } } }
    expect(names(data)).to eq(["deep"])
  end

  it "takes the first builder group in file order" do
    data = { "all" => { "children" => {
      "a" => { "children" => { "builder" => { "hosts" => { "first" => nil } } } },
      "b" => { "children" => { "builder" => { "hosts" => { "second" => nil } } } }
    } } }
    expect(names(data)).to eq(["first"])
  end

  it "has no hosts without a builder group" do
    expect(names({ "all" => { "children" => { "web" => { "hosts" => { "w1" => nil } } } } })).to be_empty
    expect(names({ "all" => { "children" => "none" } })).to be_empty
    expect(names({})).to be_empty
  end

  it "raises Error for an unreadable inventory" do
    expect { described_class.load("/nonexistent/hosts.yml") }
      .to raise_error(OsbuildProgressViewer::Error, %r{cannot read inventory /nonexistent/hosts.yml})
  end
end
