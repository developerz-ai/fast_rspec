RSpec.describe 'Third', :db do
  3.times { |i| it("runs #{i}") { expect(i).to be < 2 } }
  it('focusless') { }
end
