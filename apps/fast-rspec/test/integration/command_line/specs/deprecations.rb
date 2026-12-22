RSpec.describe 'dep' do
  it('should') { 1.should eq 1 }
  it('should fail') { 1.should eq 2 }
  it('stub') { o = Object.new; o.stub(:x) { 1 }; o.x.should == 1 }
  it('custom') { RSpec.deprecate('old thing', replacement: 'new thing') }
  it('custom 2') { RSpec.deprecate('old thing', replacement: 'new thing') }
  it('warn') { RSpec.warning('careful') }
  it('warn dep') { RSpec.warn_deprecation('raw deprecation') }
end
