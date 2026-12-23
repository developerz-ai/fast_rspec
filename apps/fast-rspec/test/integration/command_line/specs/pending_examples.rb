RSpec.describe 'pend' do
  it('fixed') { pending 'was broken'; expect(1).to eq 1 }
  it('fixed meta', pending: 'reason') { }
  it('fixed true', :pending) { }
  pending('kw fixed') { }
  pending('kw') { raise 'x' }
  it('still', pending: 'reason') { raise 'y' }
  it('still ml') { pending; expect("a\nb").to eq "a\nc" }
  skip('kw skip') { }
  it('skip meta', skip: 'r') { }
  it('skip true', :skip) { }
  it('skip late') { skip }
  it('skip failing') { expect(1).to eq 1; skip("multi\nline") }
  xdescribe('xd') { it('a') { raise } ; it('b') }
  xcontext('xc') { it('a') { raise } }
  describe('group skip', skip: 'all of it') { before(:context) { raise 'never' }; it('a') {} }
  describe('group pending', pending: 'grp') { it('a') { raise 'x' }; it('b') {} }
  it('before pending') {}
  context('bp') { before { pending 'from before' }; it('a') { raise 'x' }; it('b') { } }
  context('bs') { before { skip 'from before' }; it('a') { raise 'x' } }
  context('bcs') { before(:context) { skip 'from ctx' }; it('a') { raise 'x' }; it('b') {} }
  context('after') { after { raise 'aft' }; it('pend after') { pending; raise 'x' } ; it('pend after ok') { pending } }
end
