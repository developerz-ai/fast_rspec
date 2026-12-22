# frozen_string_literal: true

require 'helper' # the suite's own, which every spec file requires first

# Private classes of upstream's that four spec files name outside of their examples. Without them
# those files would not load at all, and take their other examples with them. An empty class makes the
# examples about it fail one by one, where they are counted. No other constant gets a stand-in, and
# one that we have must not be here: `const_set` would replace it.
{ SimpleCov::LinesClassifier => %i[SkipState], SimpleCov::Result => %i[MissingSourceFilesReporter SourceFileBuilder],
  SimpleCov::SourceFile => %i[RubyDataParser],
  SimpleCov::StaticCoverageExtractor => %i[ValuePositions] }.each do |owner, names|
  names.each do |name|
    raise "#{owner}::#{name} is ours: take it out of #{__FILE__}" if owner.const_defined?(name, false)

    owner.const_set(name, Class.new)
  end
end

# These stub the private method that waits for other workers. Ours has another name, so it waited in
# earnest, five times the minute it may take, for examples that fail or pass just the same.
RSpec.configure do |config|
  config.before do |example|
    next unless example.full_description.start_with?('SimpleCov.wait_for_other_processes')

    allow(SimpleCov).to receive(:parallel_wait_timeout).and_return(0)
  end
end
