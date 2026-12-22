# frozen_string_literal: true

require 'open3'
require 'rbconfig'

class VCRCompatTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  PATHS = Dir.glob('vcr{.rb,/**/*.rb}', base: "#{LIB}/compat").map { |path| path.delete_suffix('.rb') }.freeze
  # These need their client installed.
  CLIENTS = /excon|faraday|typhoeus/

  def test_every_path_is_ours_and_no_upstream_file_loads
    code = <<~RUBY
      #{PATHS.grep_v(CLIENTS).inspect}.each { |path| require path }
      puts $LOADED_FEATURES.grep(%r{gems/(vcr|webmock|addressable|crack|hashdiff)-|oracles/(vcr|webmock)/lib})
    RUBY
    out, status = Open3.capture2e(RbConfig.ruby, '-W0', "-I#{LIB}/compat", "-I#{LIB}", '-e', code)

    assert_predicate status, :success?, out
    assert_equal '', out
  end
end
