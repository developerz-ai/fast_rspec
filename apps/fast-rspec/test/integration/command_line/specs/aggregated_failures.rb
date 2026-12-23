RSpec.describe 'agg' do
  it('meta', :aggregate_failures) { expect(1).to eq 2; expect("a\nb").to eq "a\nc" }
  it('meta error', :aggregate_failures) { expect(1).to eq 2; raise 'boom' }
  it('block') { aggregate_failures('label') { expect(1).to eq 2; expect(3).to eq 4 }; }
  it('block one') { aggregate_failures { expect(1).to eq 2 } }
  it('nested') { aggregate_failures('out') { expect(0).to eq 9; aggregate_failures('in') { expect(1).to eq 2; expect(3).to eq 4 } } }
  it('block meta') { aggregate_failures('m', a: 1) { expect(1).to eq 2; expect(3).to eq 4 } }
  it('with after') { aggregate_failures { expect(1).to eq 2; expect(2).to eq 3 } }
  context('aft') { after { raise 'after' }; it('x', :aggregate_failures) { expect(1).to eq 2; expect(2).to eq 3 }; it('y') { expect(1).to eq 2 }; it('z') {} }
  it('pending agg', :aggregate_failures) { pending; expect(1).to eq 2; expect(3).to eq 4 }
  it('skip agg', :aggregate_failures) { expect(1).to eq 2; skip 'x' }
end
