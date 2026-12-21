# frozen_string_literal: true

module Minitest
  # The assertions in `_(value).must_…` form.
  module Expectations
    infect_an_assertion :assert_empty,         :must_be_empty, :unary
    infect_an_assertion :assert_equal,         :must_equal
    infect_an_assertion :assert_in_delta,      :must_be_close_to
    infect_an_assertion :assert_in_delta,      :must_be_within_delta
    infect_an_assertion :assert_in_epsilon,    :must_be_within_epsilon
    infect_an_assertion :assert_includes,      :must_include, :reverse
    infect_an_assertion :assert_instance_of,   :must_be_instance_of
    infect_an_assertion :assert_kind_of,       :must_be_kind_of
    infect_an_assertion :assert_match,         :must_match
    infect_an_assertion :assert_nil,           :must_be_nil, :unary
    infect_an_assertion :assert_operator,      :must_be, :reverse
    infect_an_assertion :assert_output,        :must_output, :block
    infect_an_assertion :assert_path_exists,   :path_must_exist, :unary
    infect_an_assertion :assert_pattern,       :must_pattern_match, :block
    infect_an_assertion :assert_raises,        :must_raise, :block
    infect_an_assertion :assert_respond_to,    :must_respond_to, :reverse
    infect_an_assertion :assert_same,          :must_be_same_as
    infect_an_assertion :assert_silent,        :must_be_silent, :block
    infect_an_assertion :assert_throws,        :must_throw, :block

    infect_an_assertion :refute_empty,         :wont_be_empty, :unary
    infect_an_assertion :refute_equal,         :wont_equal
    infect_an_assertion :refute_in_delta,      :wont_be_close_to
    infect_an_assertion :refute_in_delta,      :wont_be_within_delta
    infect_an_assertion :refute_in_epsilon,    :wont_be_within_epsilon
    infect_an_assertion :refute_includes,      :wont_include, :reverse
    infect_an_assertion :refute_instance_of,   :wont_be_instance_of
    infect_an_assertion :refute_kind_of,       :wont_be_kind_of
    infect_an_assertion :refute_match,         :wont_match
    infect_an_assertion :refute_nil,           :wont_be_nil, :unary
    infect_an_assertion :refute_operator,      :wont_be, :reverse
    infect_an_assertion :refute_path_exists,   :path_wont_exist, :unary
    infect_an_assertion :refute_pattern,       :wont_pattern_match, :block
    infect_an_assertion :refute_respond_to,    :wont_respond_to, :reverse
    infect_an_assertion :refute_same,          :wont_be_same_as
  end
end
