# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'

class VCRWiringTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)

  # It would refuse every request that has no cassette.
  def test_a_directory_alone_does_not_load_it
    assert_equal 'false false', run_wiring(<<~RUBY, 'spec/cassettes')
      WIRING.install!
      print [WIRING.applies?, defined?(VCR) ? true : false].join(' ')
    RUBY
  end

  def test_uses_the_cassettes_that_are_there
    assert_equal 'true false spec/cassettes true', run_wiring(<<~RUBY, 'spec/cassettes')
      require 'fast_rspec/batteries/vcr'
      print WIRING.applies?, ' ', WIRING.configured_by_user?, ' '
      2.times { WIRING.install! }
      print VCR.configuration.cassette_library_dir.delete_prefix(Dir.pwd + '/'), ' '
      print !VCR::LibraryHooks::WebMock.nil?
    RUBY
  end

  def test_without_cassettes_it_stays_out_of_the_way
    assert_equal 'nil false', run_wiring(<<~RUBY)
      require 'fast_rspec/batteries/vcr'
      WIRING.install!
      print VCR.configuration.cassette_library_dir.inspect, ' ', VCR::LibraryHooks.const_defined?(:WebMock, false)
    RUBY
  end

  def test_the_users_own_configuration_is_kept
    assert_equal 'true mine', run_wiring(<<~RUBY, 'spec/cassettes')
      require 'fast_rspec/batteries/vcr'
      VCR.configure { |config| config.cassette_library_dir = 'mine' }
      print WIRING.configured_by_user?, ' '
      WIRING.install!
      print File.basename(VCR.configuration.cassette_library_dir)
    RUBY
  end

  private

  def run_wiring(code, *dirs)
    setup = "require 'fast_rspec'; require 'fast_rspec/batteries/vcr/wiring'; " \
            'WIRING = FastRspec::Batteries::VCR::Wiring; '
    Dir.mktmpdir do |project|
      dirs.each { |dir| FileUtils.mkdir_p("#{project}/#{dir}") }
      out, status = Open3.capture2e(RbConfig.ruby, '-W0', "-I#{LIB}", '-e', setup + code, chdir: File.realpath(project))

      assert_predicate status, :success?, out
      out
    end
  end
end
