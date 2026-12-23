# frozen_string_literal: true

require 'tempfile'
require 'zlib'
require_relative 'support'

# What is noted of a file or stream before the client sends it. The values are those of WebMock 6.0.0.
class WebMockUploadBodyTest < Minitest::Test
  TEXT = "h\u00E9llo #{'0123456789' * 5000}".freeze

  # A file may be larger than the memory.
  def test_no_more_is_read_than_goes_out
    with_file do |file|
      read = 0
      file.define_singleton_method(:read) { |*args| super(*args).tap { |bytes| read += bytes.to_s.bytesize } }

      assert_equal TEXT.byteslice(0, 10).b, sent(file, '10')
      assert_operator read, :<, 20_000
      assert_equal TEXT, file.read
    end
  end

  def test_the_length_that_the_header_gives
    lengths = { nil => 50_007, '10' => 10, 10 => 10, '9000' => 9000, '20000' => 20_000, '99999999' => 50_007,
                '0' => 0, 'x' => 0, '-5' => 0 }
    with_file do |file|
      streams = [file, StringIO.new(TEXT), Zlib::GzipReader.new(StringIO.new(Zlib.gzip(TEXT)))]

      streams.product(lengths.to_a) do |stream, (length, size)|
        assert_equal TEXT.b.byteslice(0, size), sent(stream, length)
      end

      assert_equal([TEXT] * 3, streams.map(&:read))
    end
  end

  # IO#pos forgets what has been pushed back, and seeking drops it.
  def test_a_file_with_bytes_pushed_back_is_left_as_it_was
    rests = { 0 => "XYZ#{TEXT}", 7 => "XYZ#{TEXT.byteslice(7..)}", TEXT.bytesize => 'XYZ' }

    rests.to_a.product([1, 3, 10, 9000, nil]) do |(position, rest), length|
      with_file do |file|
        file.read(position)
        file.ungetbyte('XYZ')

        assert_equal [length ? rest.b.byteslice(0, length) : rest.b, rest], [sent(file, length), file.read]
      end
    end
  end

  private

  def sent(stream, length)
    WebMock::Util::UploadBody.sent(stream, length ? { 'content-length' => length } : {})
  end

  def with_file
    Tempfile.create do |file|
      file.write(TEXT)
      file.rewind
      yield file
    end
  end
end
