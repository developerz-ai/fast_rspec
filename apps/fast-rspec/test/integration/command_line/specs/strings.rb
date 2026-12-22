RSpec.describe 'd' do
  it('ml') { expect("a\nb\nc\nd\n").to eq "a\nx\nc\nd\n" }
  it('ml no newline') { expect("a\nb").to eq "a\nb\n" }
  it('ml long') { expect((1..40).map(&:to_s).join("\n")).to eq((1..40).map { |i| i == 20 ? 'x' : i.to_s }.join("\n")) }
  it('ml two hunks') { expect((1..40).map(&:to_s).join("\n")).to eq((1..40).map { |i| [3, 30].include?(i) ? 'x' : i.to_s }.join("\n")) }
  it('ws') { expect("a \n\tb").to eq "a\nb" }
  it('crlf') { expect("a\r\nb").to eq "a\nb" }
  it('not eq') { expect("a\nb").not_to eq "a\nb" }
  it('empty') { expect('').to eq "a\nb" }
  it('match') { expect("a\nb").to match(/zz/) }
  it('match str') { expect("a\nb").to match("zz") }
  it('include') { expect("a\nb").to include("zz\nyy") }
  it('start') { expect("a\nb").to start_with("zz") }
end
