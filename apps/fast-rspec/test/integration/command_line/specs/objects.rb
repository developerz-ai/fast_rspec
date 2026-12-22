P = Struct.new(:a, :b)
class Obj; def initialize(a) = @a = a; end
class Ins; def inspect = "#<Ins\n two lines>"; end
class Bad; def inspect = raise('no inspect'); end
RSpec.describe 'd' do
  it('h') { expect({ a: 1, b: 2 }).to eq({ a: 1, b: 3 }) }
  it('nested') { expect({ a: { b: [1, 2, { c: 3 }] }, 'x' => 1 }).to eq({ a: { b: [1, 2, { c: 4 }] }, 'x' => 1 }) }
  it('big') { expect((1..15).to_h { |i| ["key#{i}", 'v' * i] }).to eq((1..15).to_h { |i| ["key#{i}", 'v' * (i == 7 ? 1 : i)] }) }
  it('arr') { expect([1, 2, 3]).to eq [1, 3, 2] }
  it('arr contain') { expect([1, 2, 3]).to contain_exactly(1, 4, 3, 5) }
  it('arr match') { expect([1, 2]).to match_array([2, 3]) }
  it('arr not contain') { expect([1, 2]).not_to contain_exactly(2, 1) }
  it('long arr') { expect((1..100).to_a).to eq((2..100).to_a) }
  it('struct') { expect(P.new(1, 2)).to eq P.new(1, 3) }
  it('obj') { expect(Obj.new(1)).to eq Obj.new(2) }
  it('obj be') { expect(Obj.new(1)).to be Obj.new(2) }
  it('equal') { expect('a').to equal 'a' }
  it('eql') { expect(1).to eql 1.0 }
  it('ins') { expect(Ins.new).to eq Ins.new }
  it('bad') { expect(Bad.new).to eq 1 }
  it('time') { expect(Time.at(0, 123, :usec).utc).to eq Time.at(0, 124, :usec).utc }
  it('date') { require 'date'; expect(DateTime.new(2020)).to eq DateTime.new(2021) }
  it('float') { expect(0.1 + 0.2).to eq 0.3 }
  it('within') { expect(0.1).to be_within(0.01).of(0.3) }
  it('nil') { expect(nil).to eq false }
  it('true') { expect(nil).to be true }
  it('truthy') { expect(nil).to be_truthy }
  it('sym') { expect(:a).to eq 'a' }
  it('regexp') { expect(/a/).to eq(/b/) }
  it('class') { expect(String).to eq Integer }
  it('range') { expect(1..2).to eq 1..3 }
  it('proc') { expect(proc {}).to eq 3 }
  it('hash inc') { expect({ a: 1, b: 2 }).to include(a: 2, c: 3) }
  it('hash inc key') { expect({ a: 1 }).to include(:c, :d) }
  it('have_attributes') { expect(P.new(1, 2)).to have_attributes(a: 2, b: 2) }
  it('match h') { expect({ a: 1, b: { c: 2 } }).to match(a: Integer, b: { c: String }) }
  it('a_hash') { expect({ a: { b: 1 } }).to match(a: a_hash_including(b: 2)) }
  it('set') { expect(Set[1, 2]).to eq Set[1, 3] }
  it('all') { expect([1, 2, 'x']).to all(be_an(Integer)) }
  it('and') { (expect(5).to be > 6) and 1 }
  it('compound') { expect(5).to (be > 6).and(be < 3) }
  it('compound or') { expect(5).to eq(6).or eq(7) }
  it('satisfy') { expect(5).to satisfy { |x| x > 9 } }
  it('satisfy named') { expect(5).to satisfy('be large') { |x| x > 9 } }
  it('predicate') { expect([1]).to be_empty }
  it('have') { expect({}).to have_key(:a) }
  it('exist') { expect(File).to exist('nope') }
  it('respond') { expect(1).to respond_to(:foo, :bar) }
  it('kind') { expect(1).to be_a_kind_of String }
  it('cover') { expect(1..3).to cover(5) }
  it('no matcher') { expect(1).to 1 }
  it('undefined') { undefined_thing }
  it('nil method') { nil.foo }
  it('custom msg') { expect(1).to eq(2), 'because' }
  it('custom proc') { expect(1).to eq(2), -> { "lazy\nlines" } }
  it('fail') { fail }
  it('fail msg') { fail 'why' }
  it('RSpec fail') { RSpec::Expectations.fail_with('direct', 1, 2) }
  it('block') { expect { 1 }.to eq 1 }
  it('value block') { expect(1).to raise_error }
end
