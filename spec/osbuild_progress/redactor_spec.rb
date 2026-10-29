# frozen_string_literal: true

RSpec.describe OsbuildProgress::Redactor do
  def redact(text) = described_class.call(text)

  it "redacts credential values in JSON stage options" do
    expect(redact('  "password": "$6$salt$hash", "Token" : "abc", "user": "b08x"'))
      .to eq('  "password": "[REDACTED]", "Token" : "[REDACTED]", "user": "b08x"')
  end

  it "redacts --password and --passwd arguments" do
    expect(redact("user --name=b08x --password=hunter2 --PASSWD  hunter3 --groups=wheel"))
      .to eq("user --name=b08x --password=[REDACTED] --PASSWD  [REDACTED] --groups=wheel")
  end

  it "redacts the kickstart rootpw value after its flags" do
    expect(redact("rootpw --iscrypted --lock hunter2")).to eq("rootpw --iscrypted --lock [REDACTED]")
  end

  it "redacts every crypt hash on a line" do
    expect(redact("a $6$salt$one b $y$j9T$two c $2b$10$three"))
      .to eq("a [REDACTED] b [REDACTED] c [REDACTED]")
  end

  it "leaves lines without credentials unchanged" do
    line = "org.osbuild.rpm: 0123 {"
    expect(redact(line)).to eq(line)
  end
end
