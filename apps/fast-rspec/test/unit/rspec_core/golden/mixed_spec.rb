# frozen_string_literal: true

RSpec.configure do |config|
  config.before(:suite) { RSpec.configuration.reporter.message 'suite message' }
  config.before(:each, :tagged) { |example| example.metadata[:extra_failure_lines] = ['see screenshot'] }
end

RSpec.shared_examples('shared') { |n| it("shares #{n}") { expect(n).to eq 1 } }

RSpec.describe 'A' do
  it('passes') { puts 'printed by A' }
  it('fails', :tagged) { expect([1, 2]).to eq [1, 3] }
  it { expect(5).to eq 5 }
  it('aggregates', :aggregate_failures) do
    expect(1).to eq 2
    expect(3).to eq 4
    raise 'also'
  end
  it('deprecates') { RSpec.deprecate('old thing', replacement: 'new thing') }
  include_examples 'shared', 2
  it('is anonymous') { raise Class.new(StandardError), 'anon' }
  it('has a cause') do
    raise 'inner'
  rescue StandardError
    raise ArgumentError, 'outer'
  end
end

RSpec.describe 'B' do
  before(:context) do
    @value = 4
    puts 'context B'
  end
  after(:context) { puts 'context B done' }
  it('sees the ivar') { expect(@value).to eq 4 }
  it 'is not written yet'
  pending('is expected to fail') { expect(1).to eq 2 }
  pending('is fixed') { nil }
  it('skips') { skip 'because' }
  describe('nested') do
    it_behaves_like 'shared', 1
    it_behaves_like 'shared', 3
  end
end

RSpec.describe('Broken before') do
  before(:context) { raise 'ctx' }
  it('is x') { nil }
  it('is y') { nil }
end

RSpec.describe('Broken after') do
  after(:context) { raise 'after ctx' }
  it('is z') { nil }
end

RSpec.describe('Large') do
  8.times { |i| describe("group #{i}") { 3.times { |j| it("example #{j}") { raise 'c' if i == 4 && j == 1 } } } }
end
