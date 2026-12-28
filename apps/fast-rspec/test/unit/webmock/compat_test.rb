# frozen_string_literal: true

require 'open3'
require 'rbconfig'

class WebMockCompatTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  PATHS = Dir.glob('webmock{.rb,/**/*.rb}', base: "#{LIB}/compat").map { |path| path.delete_suffix('.rb') }.freeze
  # These need their test framework, or define things at the top level of a cucumber run.
  FRAMEWORKS = %w[webmock/cucumber webmock/minitest webmock/rspec webmock/test_unit].freeze

  def test_every_path_is_ours_and_no_upstream_file_loads
    out = ruby(<<~RUBY)
      #{(PATHS - FRAMEWORKS).inspect}.each { |path| require path }
      puts $LOADED_FEATURES.grep(%r{gems/(webmock|addressable|crack|hashdiff)-|oracles/webmock/lib})
    RUBY

    assert_equal '', out
  end

  def test_minitest_integration_resets_after_each_test
    out = ruby(<<~RUBY)
      require 'webmock/minitest'
      class T < Minitest::Test
        def self.test_order = :alpha
        def test_a = stub_request(:get, 'example.com') && assert_equal('', Net::HTTP.get(URI('http://example.com')))
        def test_b
          assert_raises(WebMock::NetConnectNotAllowedError) { Net::HTTP.get(URI('http://example.com')) }
          error = assert_raises(Minitest::Assertion) { assert_requested(:get, 'other.com') }
          assert_includes error.message, 'was expected to execute 1 time but it executed 0 times'
        end
      end
      puts Minitest.run(['--seed', '1']) ? 'green' : 'red'
      $stdout.flush
      exit!(true)
    RUBY

    assert_equal 'green', out.lines.last.chomp
  end

  # Error messages and `be_an_instance_of(Net::HTTP)` show it.
  def test_the_class_that_stands_in_for_net_http_has_its_name
    assert_equal "Net::HTTP\n", ruby("require 'webmock'; WebMock.enable!; puts Net::HTTP")
  end

  # The clients' own code never runs: a file with the client's name stands in for it.
  def test_a_client_loaded_after_webmock_is_intercepted
    out = ruby(<<~RUBY)
      require 'webmock'
      WebMock.enable!
      Dir.mktmpdir do |dir|
        File.write("\#{dir}/patron.rb", 'module Patron; class Session; def handle_request(r) = :real; end; end')
        $LOAD_PATH.unshift(dir)
        puts WebMock::HttpLibAdapterRegistry.instance.http_lib_adapters.key?(:patron)
        require 'patron'
        puts Patron::Session
        WebMock.disable!
        puts Patron::Session
      end
    RUBY

    assert_equal "false\nWebMock::HttpLibAdapters::PatronAdapter::WebMockPatronSession\nPatron::Session\n", out
  end

  def test_a_client_loaded_late_keeps_its_exception_to_disable
    out = ruby(<<~RUBY)
      require 'webmock'
      WebMock.disable!(except: [:patron])
      Dir.mktmpdir do |dir|
        File.write("\#{dir}/patron.rb", 'module Patron; class Session; def handle_request(r) = :real; end; end')
        $LOAD_PATH.unshift(dir)
        require 'patron.rb'
        puts Patron::Session
      end
    RUBY

    assert_equal "WebMock::HttpLibAdapters::PatronAdapter::WebMockPatronSession\n", out
  end

  def test_an_empty_body_of_the_http_gem_is_binary_as_upstream_records_it
    out = ruby(<<~RUBY)
      module HTTP; VERSION = '5'; Chainable = Module.new; class Client; end; end
      require 'webmock'
      request = Struct.new(:verb, :uri, :headers, :body)
      [[], ['é']].each do |body|
        p WebMock::HttpLibAdapters::HttpRbAdapter.build_request_signature(request.new(:get, 'http://a.b/', {}, body)).body.encoding
      end
    RUBY

    assert_equal [Encoding::BINARY, Encoding::UTF_8].map { |encoding| "#{encoding.inspect}\n" }.join, out
  end

  # `IO.copy_stream`, by which the http gem reads a form, a file or a stream, has one string for all parts.
  def test_a_body_that_the_http_gem_reads_into_one_string
    out = ruby(<<~RUBY)
      module HTTP; VERSION = '6'; Chainable = Module.new; class Client; end; end
      require 'webmock'
      parts = Struct.new(:io) do
        def each(&block)
          IO.copy_stream(io, Object.new.tap { |sink| sink.define_singleton_method(:write) { |part| block.call(part); part.bytesize } })
        end
      end
      request = Struct.new(:verb, :uri, :headers, :body).new(:post, 'http://a.b/', {}, parts.new(StringIO.new('é' * 20_000)))
      body = WebMock::HttpLibAdapters::HttpRbAdapter.build_request_signature(request).body.b
      p body.bytesize, body == ('é' * 20_000).b
    RUBY

    assert_equal "40000\ntrue\n", out
  end

  # Rack is the application's, which need not have loaded it for an app that is a lambda.
  def test_to_rack_loads_rack
    out = ruby(<<~RUBY)
      require 'webmock'
      WebMock.enable!
      Dir.mktmpdir do |dir|
        File.write("\#{dir}/rack.rb", "module Rack; RELEASE = '3.0'; module Utils; HTTP_STATUS_CODES = { 200 => 'OK' }; end; end")
        $LOAD_PATH.unshift(dir)
        WebMock.stub_request(:get, 'a.b/c').to_rack(->(env) { [200, {}, [env['PATH_INFO']]] })
        puts Net::HTTP.get(URI('http://a.b/c'))
      end
    RUBY

    assert_equal "/c\n", out
  end

  # As webmock-twirp does for requests of its own kind.
  EXTENSION = <<~'RUBY'
    module Worded
      private def add_body_diff(stub, text) = text << WebMock::RequestBodyDiff.new(@request_signature, stub).theirs
    end
    class WebMock::RequestBodyDiff
      def theirs = "their diff of #{request_signature.uri.host} and #{request_stub.request_pattern.method_pattern}"
    end
    class WebMock::NetConnectNotAllowedError
      def self.new(signature)
        snippet = WebMock::RequestSignatureSnippet.new(signature).extend(Worded)
        super.tap { |error| error.define_singleton_method(:message) { "theirs:#{snippet.request_stubs}" } }
      end
    end
  RUBY

  def test_an_extension_may_word_the_failure_itself
    out = ruby(<<~RUBY)
      require 'webmock'
      #{EXTENSION}
      WebMock.enable!
      WebMock::API.stub_request(:get, 'http://a.b/')
      begin
        Net::HTTP.get(URI('http://c.d/'))
      rescue WebMock::NetConnectNotAllowedError => e
        puts e.message.delete("\n")
      end
    RUBY

    assert_equal "theirs:registered request stubs:stub_request(:get, \"http://a.b/\")their diff of c.d and get\n", out
  end

  # The http gem is told by its version, which a constant of the application's at the top level is not.
  def test_an_http_client_of_the_application_is_not_taken_for_the_http_gem
    out = ruby(<<~RUBY)
      require 'webmock'
      module HTTP; VERSION = '1.0'; class Client; def perform = :ours; end; end
      WebMock.enable!
      p WebMock::HttpLibAdapterRegistry.instance.http_lib_adapters.keys, HTTP::Client.new.perform
    RUBY

    assert_equal "[:net_http]\n:ours\n", out
  end

  private

  def ruby(code)
    out, status = Open3.capture2e(RbConfig.ruby, '-W0', "-I#{LIB}/compat", "-I#{LIB}", '-rtmpdir', '-e', code)

    assert_predicate status, :success?, out
    out
  end
end
