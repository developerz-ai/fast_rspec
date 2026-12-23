RSpec.describe 'Mixed' do
  it('passes') { expect(1).to eq 1 }
  it('fails') { expect(1).to eq 2 }
  it('raises') { raise ArgumentError, 'boom' }
  it('is pending') { pending 'later'; expect(1).to eq 2 }
  it 'has no body'
  xit('is skipped') { raise 'never' }
  it('skips itself') { skip 'not here' }
  context 'nested', :slow do
    it('passes too') { expect([1]).to include 1 }
    it('is tagged', :fast, type: :model) { expect(nil).to be_nil }
    describe '#deep' do
      specify { expect(5).to be > 3 }
      specify { expect(5).to be < 3 }
      it { is_expected.to eq 'nested' }
    end
  end
end
