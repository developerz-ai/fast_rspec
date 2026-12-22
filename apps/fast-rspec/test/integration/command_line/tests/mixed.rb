class MixedTest < Minitest::Test
  i_suck_and_my_tests_are_order_dependent!
  def test_a_pass = assert(true)
  def test_b_fail = assert_equal(1, 2)
  def test_c_error = raise(ArgumentError, 'boom')
  def test_d_skip = skip('later')
  def test_e_skip_bare = skip
  def test_f_ml = assert_equal("a\nb\nc\n", "a\nx\nc\n")
  def test_g_flunk = flunk
  def test_h_msg = assert(false, 'custom message')
  def test_i_msg_proc = assert_equal(1, 2, -> { 'lazy' })
  def test_j_no_assert = nil
end
