# frozen_string_literal: true

require 'helper' # the suite's own, which every spec file requires first
require 'simplecov/cli'

# Private classes of upstream's that five spec files name outside of their examples. Without them
# those files would not load at all, and take their other examples with them. An empty class makes the
# examples about it fail one by one, where they are counted. No other constant gets a stand-in, and
# one that we have must not be here: `const_set` would replace it.
%w[LinesClassifier::SkipState Result::MissingSourceFilesReporter Result::SourceFileBuilder SourceFile::RubyDataParser
   StaticCoverageExtractor::ValuePositions CLI::Show::Annotator CLI::Status CLI::Status::Facts].each do |path|
  owner, _, name = path.rpartition('::')
  owner = SimpleCov.const_get(owner)
  raise "#{owner}::#{name} is ours: take it out of #{__FILE__}" if owner.const_defined?(name, false)

  owner.const_set(name, Class.new)
end

# Groups that left_out.txt names, by how their descriptions begin.
LEFT_OUT = File.readlines("#{__dir__}/left_out.txt", chomp: true).grep(/\ASimpleCov::/)

# These stub the private method that waits for other workers. Ours has another name, so it waited in
# earnest, five times the minute it may take, for examples that fail or pass just the same.
RSpec.configure do |config|
  config.filter_run_excluding full_description: /\A#{Regexp.union(LEFT_OUT)}/
  config.before do |example|
    next unless example.full_description.start_with?('SimpleCov.wait_for_other_processes')

    allow(SimpleCov).to receive(:parallel_wait_timeout).and_return(0)
  end
end
