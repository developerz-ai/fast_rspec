RSpec::Matchers.define(:be_multiple) do |n|
  match { |a| (a % n).zero? }
  chain(:and_big) { @big = true }
  diffable
end
RSpec::Matchers.define(:says) { match { |a| raise 'inside' } }
RSpec::Matchers.define(:msg) { match { false }; failure_message { |a| "custom #{a}" }; failure_message_when_negated { 'neg' }; description { 'desc' } }
RSpec::Matchers.define_negated_matcher(:not_multiple, :be_multiple)
class Old; def matches?(a) = false; def failure_message = 'old fail'; def description = 'old'; end
RSpec.describe('m') { it { expect(5).to be_multiple(2) }; it { expect(4).to be_multiple(2) }; it { expect(1).to says }; it { expect(1).to msg }; it { expect(4).to not_multiple(2) }; it { expect(1).to Old.new }; it { expect(4).not_to be_multiple(2).and_big } }
