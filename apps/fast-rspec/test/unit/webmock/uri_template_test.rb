# frozen_string_literal: true

require_relative 'support'

class WebMockURITemplateTest < Minitest::Test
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
end
