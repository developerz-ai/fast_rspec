RSpec.describe 'hooks' do
  context('before') { before { raise 'be' }; it('a') {}; it('b') { raise 'never' } }
  context('before context') { before(:context) { raise 'bc' }; it('a') {}; it('b') {}; describe('n') { it('c') {} } }
  context('after') { after { raise 'ae' }; it('a') {}; it('b') { raise 'own' } }
  context('two afters') { after { raise 'ae1' }; after { raise 'ae2' }; it('a') {}; it('b') { raise 'own' } }
  context('after context') { after(:context) { raise 'ac' }; it('a') {} }
  context('after context exp') { after(:context) { expect(1).to eq 2 }; it('a') {} }
  context('around before') { around { |ex| raise 'ar'; ex.run }; it('a') {} }
  context('around after') { around { |ex| ex.run; raise 'ar2' }; it('a') {}; it('b') { raise 'own' } }
  context('around no run') { around { |ex| }; it('a') { raise 'never' } }
  context('around expectation') { around { |ex| ex.run; expect(1).to eq 2 }; it('a') {} }
  context('let') { let(:x) { raise 'let' }; it('a') { x } }
  context('let!') { let!(:x) { raise 'let!' }; it('a') { } }
  context('subject') { subject { raise 'subj' }; it { is_expected.to eq 1 } }
  context('before exp') { before { expect(1).to eq 2 }; it('a') {} }
  context('before skip') { before { skip 'hook' }; after { raise 'aft' }; it('a') {} }
end
