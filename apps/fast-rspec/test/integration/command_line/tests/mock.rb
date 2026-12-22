require 'minitest/mock'
class A < Minitest::Test
  i_suck_and_my_tests_are_order_dependent!
  def m = Minitest::Mock.new
  def test_1 = m.expect(:a, 1).verify
  def test_2 = m.expect(:a, 1).a(3)
  def test_3 = m.b
  def test_4 = (x = m; x.expect(:a, 1, [2]); x.a(3))
  def test_5 = (x = m; x.expect(:a, 1, [2]); x.a(2); x.a(2))
  def test_6 = (x = m; x.expect(:a, 1, k: 1); x.a(k: 2))
  def test_7 = Time.stub(:nope, 1) { }
  def test_8 = Time.stub(:now, 1) { assert_equal 2, Time.now }
  def test_9 = (x = m; x.expect(:a, 1) { |y| y == 1 }; x.a(2))
end
