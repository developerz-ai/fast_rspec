# frozen_string_literal: true

require 'fast_rspec/batteries/webmock'

# Stands in for Addressable::URI in specs that got it from upstream WebMock.
class WebMockURITest < Minitest::Test
  # RFC 3986, section 5.4, and what Addressable 2 makes of the rest.
  REFERENCES = {
    'http://a/b/c/d;p?q' => {
      'g:h' => 'g:h', './g/' => 'http://a/b/c/g/', '/g' => 'http://a/g', '//g' => 'http://g', '?y' => 'http://a/b/c/d;p?y',
      '#s' => 'http://a/b/c/d;p?q#s', 'g?y#s' => 'http://a/b/c/g?y#s', '..' => 'http://a/b/', '../../../g' => 'http://a/g',
      'g;x=1/../y' => 'http://a/b/c/y', 'g?y/../x' => 'http://a/b/c/g?y/../x'
    },
    'http://u:p@a:8080' => { 'g' => 'http://u:p@a:8080/g', '//b/c' => 'http://b/c' },
    'http://a/b?q=1#f' => { '' => 'http://a/b?q=1#f', 'c' => 'http://a/c' }
  }.freeze

  def test_joins_references_as_a_browser_does
    REFERENCES.each do |base, expected|
      uri = Addressable::URI.parse(base)

      assert_equal(expected.values, expected.keys.map { |reference| (uri + reference).to_s })
      assert_equal base, uri.to_s
    end
  end

  def test_query_mapper_accepts_an_empty_key
    assert_equal({ '' => '1' }, WebMock::Util::QueryMapper.query_to_values('=1'))
  end

  def test_joins_several
    assert_equal 'http://a/b/c/d?e', Addressable::URI.join('http://a/b/', 'c/', 'd?e').to_s
  end
end
