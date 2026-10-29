# frozen_string_literal: true

ISO8601 = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\z/
ORDINAL = /(\d+)(?:st|nd|rd|th)/

def non_result_records
  @records.reject { |r| r["event"] == "result" }
end

def assert_record(record, table)
  table.raw.each do |key, value|
    expect(record.fetch(key)).to eq(coerce(value)), "#{key}: #{record.inspect}"
  end
end

Given(/^the build working directory is "([^"]*)"$/) do |dir|
  @build_cwd = dir
end

When(/^the parser reads the fixture "([^"]*)"$/) do |name|
  parse_lines(fixture_lines(name))
end

When(/^the parser reads the fixture "([^"]*)" and the exit code (\d+)$/) do |name, code|
  parse_lines(fixture_lines(name), exit_code: code.to_i)
end

Given(/^image-builder output "(.*)"$/) do |text|
  @input_lines = unquote(%("#{text}")).split("\n")
end

Given(/^image-builder output line (".*")$/) do |text|
  @input_lines = [unquote(text)]
end

Given(/^image-builder output contains the line '(.*)' before more output$/) do |line|
  @input_lines = ["Manifest generation step", line, "Image building step", "more output"]
end

Given(/^image-builder output with one line of (\d+) "A" characters$/) do |count|
  @input_lines = ["A" * count.to_i]
end

Given(/^image-builder output ends with "(.*)"$/) do |line|
  @input_lines = ["Manifest generation step", "Image building step", line]
end

When(/^the parser reads it(?: with the exit code (\d+)| and the exit code (\d+))?$/) do |with_code, and_code|
  code = with_code || and_code
  @error = nil
  begin
    parse_lines(@input_lines, exit_code: code&.to_i)
  rescue StandardError => e
    @error = e
  end
end

Then("no exception is raised") do
  expect(@error).to be_nil
end

Then(/^exactly 1 record with event "log" is emitted for that line$/) do
  expect(non_result_records.size).to eq(1)
  expect(non_result_records.first["event"]).to eq("log")
end

Then(/^exactly (\d+) records? ha(?:s|ve) event "([^"]*)"$/) do |count, event|
  @selected = @records.select { |r| r["event"] == event }
  expect(@selected.size).to eq(count.to_i)
end

Then(/^that record has status "([^"]*)"$/) do |status|
  expect(@selected.first["status"]).to eq(status)
end

Then(/^the record message is at most (\d+) characters long$/) do |max|
  expect(non_result_records.first["message"].length).to be <= max.to_i
end

Then(/^the record message contains "([^"]*)"$/) do |text|
  expect(non_result_records.first["message"]).to include(text)
end

Then(/^the record message does not contain "([^"]*)"$/) do |text|
  expect(non_result_records.first["message"]).not_to include(text)
end

Then(/^every non-result record has exactly the keys "([^"]*)"$/) do |keys|
  expected = keys.split(", ")
  non_result_records.each { |r| expect(r.keys).to eq(expected) }
end

Then(/^every record "ts" matches ISO8601 with a UTC offset$/) do
  @records.each { |r| expect(r["ts"]).to match(ISO8601) }
end

Then(/^every record "(\w+)" is one of "([^"]*)"( or null)?$/) do |key, values, nullable|
  allowed = values.split(", ")
  allowed << nil if nullable
  @records.each { |r| expect(allowed).to include(r[key]) }
end

Then(/^every record "elapsed_s" is a non-negative Integer$/) do
  @records.each { |r| expect(r["elapsed_s"]).to be_a(Integer).and(be >= 0) }
end

Then(/^the "elapsed_s" values never decrease$/) do
  values = @records.map { |r| r["elapsed_s"] }
  expect(values).to eq(values.sort)
end

Then(/^it emits (\d+) records$/) do |count|
  expect(@records.size).to eq(count.to_i)
end

Then(/^it emits (\d+) records with event "([^"]*)"$/) do |count, event|
  expect(@records.count { |r| r["event"] == event }).to eq(count.to_i)
end

Then(/^the "phase" records in order have phase "([^"]*)"$/) do |phases|
  expect(@records.select { |r| r["event"] == "phase" }.map { |r| r["phase"] }).to eq(phases.split(", "))
end

Then(/^the first "phase" record has message "([^"]*)"$/) do |message|
  expect(@records.find { |r| r["event"] == "phase" }["message"]).to eq(message)
end

Then(/^the "stage" records per pipeline are:$/) do |table|
  counts = @records.select { |r| r["event"] == "stage" }.group_by { |r| r["pipeline"] }.transform_values(&:size)
  table.hashes.each { |row| expect(counts[row["pipeline"]]).to eq(row["count"].to_i) }
end

Then(/^the #{ORDINAL} "(\w+)" record has:$/) do |index, event, table|
  assert_record(@records.select { |r| r["event"] == event }.fetch(index.to_i - 1), table)
end

Then(/^the record for the line "([^"]*)" has:$/) do |line, table|
  assert_record(@records.find { |r| r["message"] == line }, table)
end

Then(/^every record before the first "Pipeline" line has pipeline null and stage null$/) do
  index = @records.index { |r| r["message"].to_s.start_with?("Pipeline ") }
  expect(index).to be_positive
  @records.first(index).each { |r| expect([r["pipeline"], r["stage"]]).to eq([nil, nil]) }
end

Then(/^the parser reports (\d+) stage durations$/) do |count|
  expect(@parser.stages.size).to eq(count.to_i)
end

Then(/^the stage duration for pipeline "([^"]*)" stage "([^"]*)" is ([\d.]+)$/) do |pipeline, stage, seconds|
  entry = @parser.stages.find { |s| s["pipeline"] == pipeline && s["stage"] == stage }
  expect(entry["duration_s"]).to eq(seconds.to_f)
end

Then(/^the last record has:$/) do |table|
  assert_record(@records.last, table)
end

Then(/^a "log" record has phase "([^"]*)" and a message starting with "([^"]*)"$/) do |phase, prefix|
  expect(@records.any? { |r| r["event"] == "log" && r["phase"] == phase && r["message"].start_with?(prefix) })
    .to be(true)
end

Then(/^the last record has status "([^"]*)", exit_code (\d+) and image_path null$/) do |status, code|
  expect(@records.last.slice("status", "exit_code", "image_path"))
    .to eq("status" => status, "exit_code" => code.to_i, "image_path" => nil)
end

Then(/^the last record has status "([^"]*)" and image_path null$/) do |status|
  expect(@records.last.slice("status", "image_path")).to eq("status" => status, "image_path" => nil)
end
