# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'

# Constants of the batteries that a suite mentions without requiring them.
class BatteriesLookupTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../lib', __dir__)

  # The second thread waits for the first one's `require`, which then returns false to it.
  def test_threads_that_mention_a_constant_while_it_loads_all_get_it
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'vcr.rb'), "sleep 0.3\nmodule VCR; end\n")
      out, err, = Open3.capture3(RbConfig.ruby, "-I#{LIB}", '-e', <<~RUBY, dir)
        require 'fast_rspec'
        $LOAD_PATH.unshift(ARGV[0])
        threads = Array.new(2) { Thread.new { VCR } }
        p threads.map { |thread| thread.value rescue $!.class }
      RUBY

      assert_equal "[VCR, VCR]\n", out, err
    end
  end
end
