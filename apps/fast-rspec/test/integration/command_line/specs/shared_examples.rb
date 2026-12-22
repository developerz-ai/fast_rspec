RSpec.shared_examples('ok') { |x| it("shares #{x}") { expect(x).to eq 1 } }
RSpec.shared_context('ctx') { let(:v) { 1 }; before { raise 'ctx' if v == 2 } }
RSpec.describe 'shared' do
  include_examples 'ok', 1
  it_behaves_like 'ok', 2
  it_should_behave_like('ok', 3) { let(:z) { 1 } }
  context('n') { include_context 'ctx'; it('a') {}; context('two') { let(:v) { 2 }; it('b') { } } }
  shared_examples('inner') { it('in') { raise 'inner' }; describe('deep') { it('er') { raise 'deeper' } } }
  it_behaves_like 'inner'
  include_examples 'inner'
end
