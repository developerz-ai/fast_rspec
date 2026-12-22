class Widget; end
RSpec.describe Widget do
  before(:context) { @x = 1 }
  let(:value) { 3 }
  it('has a value') { expect(value).to eq 3 }
  it('sees x') { expect(@x).to eq 1 }
  describe '.build' do
    subject { Widget.new }
    it { is_expected.to be_a Widget }
    it('is slow', :slow) { sleep 0.01 }
  end
end
