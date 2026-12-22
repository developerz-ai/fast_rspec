RSpec.describe 'l' * 300 do
  it('x' * 500) { expect('a' * 5000).to eq 'b' * 5000 }
  it('arr') { expect(['a' * 300] * 20).to eq ['b' * 300] }
  it('obj') { expect((1..2000).to_a).to include(3000) }
  it('msg') { raise 'm' * 10_000 }
  it('hash') { expect({ a: 'x' * 1000 }).to eq({ a: 'y' * 1000 }) }
end
