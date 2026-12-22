# encoding: utf-8
RSpec.describe 'ünïcode 日本語' do
  it('é') { expect('é').to eq 'è' }
  it('ml') { expect("日本\nb").to eq "日本\nc" }
  it('binary') { expect("\xff\xfe".b).to eq 'a' }
  it('binary vs utf8') { expect("\xc3\xa9".b).to eq 'é' }
  it('invalid') { expect("a\xffb\nc").to eq "a\nc" }
  it('utf16') { expect("a\nb".encode('UTF-16LE')).to eq "a\nc" }
  it('utf16 both') { expect("a\nb".encode('UTF-16LE')).to eq "a\nc".encode('UTF-16LE') }
  it('latin1') { expect("\xe9\nb".dup.force_encoding('ISO-8859-1')).to eq "é\nc" }
  it('sjis') { expect("日本\nb".encode('Shift_JIS')).to eq "日本\nc" }
  it('emoji') { expect("👍🏽\nx").to eq "👎\nx" }
  it('null') { expect("a\0b").to eq "a\0c" }
  it('esc') { expect("\e[31mred\e[0m\nx").to eq "red\nx" }
  it('raise binary') { raise "\xff\xfe".b }
  it('raise invalid') { raise "x\xffy" }
  it('raise ünï') { raise 'ünï' }
  it("tab\tnew\nline name") { raise 'x' }
  it('ascii-8 hash') { expect({ a: "\xff".b }).to eq({ a: "\xfe".b }) }
end
