# frozen_string_literal: true

require_relative 'support'

class WebMockURITemplateTest < Minitest::Test
  def test_encoded_query_variations_keep_nondefault_ports
    uri = WebMock::Util::URI.normalize_uri('http://a.com:8080/search?q=1')
    variations = WebMock::Util::URI.variations_with_encoded_query(uri)

    refute_includes variations, 'http://a.com/search?q=1'
    assert_includes variations, 'http://a.com:8080/search?q=1'
  end

  def test_a_query_with_a_name_the_template_lacks_does_not_match
    template = WebMock::Util::URITemplate.new('http://a.test/search{?page}')

    assert_nil template.match('http://a.test/search?other=1')
    assert_nil template.match('http://a.test/search?page=1&page=2')
    assert_equal({ 'page' => '2' }, template.match('http://a.test/search?page=2').mapping)
  end

  def test_a_hash_expands_to_names_and_values
    assert_equal 'http://a.test/s?color=red&size=m',
                 WebMock::Util::URITemplate.new('http://a.test/s{?f*}').expand(f: { color: 'red', size: 'm' }).to_s
    assert_equal 'http://a.test/s?f=color,red',
                 WebMock::Util::URITemplate.new('http://a.test/s{?f}').expand(f: { color: 'red' }).to_s
  end

  # As Addressable 2.10 extracts them.
  def test_an_exploded_query_variable_extracts_the_pairs_as_a_hash
    {
      ['{?f*}', '?color=red&size=m'] => { 'f' => { 'color' => 'red', 'size' => 'm' } },
      ['{?f*}', '?f=a&f=b'] => { 'f' => { 'f' => 'b' } },
      ['{?f*}', '?a%20b=1'] => { 'f' => { 'a b' => '1' } },
      ['{?f*}', ''] => { 'f' => nil },
      ['{?f*}', '?x'] => nil,
      ['{?a,f*}', '?x=2&a=1'] => { 'a' => '1', 'f' => { 'x' => '2' } },
      ['{?a,f*}', '?a=1&a=2'] => nil,
      ['{?f*,a}', '?a=2'] => { 'f' => nil, 'a' => '2' },
      ['{?f*,g*}', '?x=1&y=2'] => { 'f' => { 'x' => '1', 'y' => '2' }, 'g' => nil },
      ['{?f*,g*}', '?g=a&g=b'] => { 'f' => { 'g' => 'b' }, 'g' => nil },
      ['{?f*,g}', '?f=a&f=b&g=c'] => { 'f' => { 'f' => 'b' }, 'g' => 'c' },
      ['{;f*}', ';x=1;y'] => { 'f' => { 'x' => '1', 'y' => '' } }
    }.each do |(template, query), mapping|
      found = WebMock::Util::URITemplate.new("http://a.test/s#{template}").match("http://a.test/s#{query}")

      assert_equal [mapping], [found&.mapping], "#{template} #{query}"
    end
  end

  def test_an_expanded_hash_extracts_again
    template = WebMock::Util::URITemplate.new('http://a.test/s{?f*}')

    assert_equal({ 'f' => { 'color' => 'red' } }, template.extract(template.expand(f: { color: 'red' })))
  end

  def test_an_expansion_of_a_later_exploded_variable_matches
    template = WebMock::Util::URITemplate.new('http://a.test/s{?f*,g*}')

    refute_nil template.match(template.expand(g: %w[a b]))
  end
end
