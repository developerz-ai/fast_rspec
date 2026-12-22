P = Struct.new(:a, :b)
class Obj; def initialize(a) = @a = a; end
class A < Minitest::Test
  i_suck_and_my_tests_are_order_dependent!
  def test_01 = assert_equal({ a: 1, b: 2 }, { a: 1, b: 3 })
  def test_02 = assert_equal([1, 2, 3], [1, 3, 2])
  def test_03 = assert_equal((1..80).to_a, (2..80).to_a)
  def test_04 = assert_equal(P.new(1, 2), P.new(1, 3))
  def test_05 = assert_equal(Obj.new(1), Obj.new(2))
  def test_06 = assert_equal(Obj.new(1), Obj.new(1))
  def test_07 = assert_nil(1)
  def test_08 = assert_equal(nil, nil)
  def test_09 = assert_equal(nil, 1)
  def test_10 = refute_equal(1, 1)
  def test_11 = assert_in_delta(1, 2)
  def test_12 = assert_in_epsilon(1, 2)
  def test_13 = assert_match(/a/, 'b')
  def test_14 = refute_match(/a/, 'a')
  def test_15 = assert_includes([1], 2)
  def test_16 = refute_includes([1], 1)
  def test_17 = assert_empty([1])
  def test_18 = refute_empty([])
  def test_19 = assert_instance_of(String, 1)
  def test_20 = assert_kind_of(String, 1)
  def test_21 = assert_respond_to(1, :foo)
  def test_22 = assert_same('a', +'a')
  def test_23 = refute_same(1, 1)
  def test_24 = assert_operator(1, :>, 2)
  def test_25 = assert_predicate(1, :zero?)
  def test_26 = refute_predicate(0, :zero?)
  def test_27 = assert_raises(ArgumentError) { }
  def test_28 = assert_raises(ArgumentError) { raise 'other' }
  def test_29 = assert_raises(ArgumentError, KeyError) { raise 'other' }
  def test_30 = assert_raises { raise Exception, 'x' }
  def test_31 = assert_throws(:a) { throw :b }
  def test_32 = assert_throws(:a) { }
  def test_33 = assert_output('a') { print 'b' }
  def test_34 = assert_output(nil, /x/) { warn 'b' }
  def test_35 = assert_silent { puts 'b' }
  def test_36 = assert_output { }
  def test_37 = assert_path_exists('nope')
  def test_38 = refute_path_exists('.')
  def test_39 = assert_equal("a\u00e9", "a\u00e8")
  def test_40 = assert_equal("a\nb", "a\nb ")
  def test_41 = assert_equal('a\nb', "a\nb")
  def test_42 = assert_equal("\xff".b, "\xfe".b)
  def test_43 = assert_equal('x' * 500, 'y' * 500)
  def test_44 = assert(nil)
  def test_45 = assert('')
  def test_46 = refute(1)
  def test_47 = assert_equal(1.0, 1)
  def test_48 = assert_equal('1', 1)
  def test_49 = assert_send([1, :zero?]) rescue raise('no assert_send')
  def test_50 = undefined_thing
  def test_51 = (raise "multi\nline\nmessage")
  def test_52 = begin; raise 'inner'; rescue; raise 'outer'; end
  def test_53 = raise(Class.new(StandardError), 'anon')
  def test_54 = raise("\xff\xfe".b)
  def test_55 = assert_equal("日本\nb", "日本\nc")
  def test_56 = assert_equal({ 'k' => 'v' * 100 }, { 'k' => 'w' * 100 })
  def test_58 = assert_pattern { { a: 1 } => { a: String } }
  def test_59 = refute_pattern { { a: 1 } => { a: Integer } }
  def test_60 = fail_after(1990, 1, 1)
  def test_61 = skip_until(1990, 1, 1, 'msg')
  def test_62 = skip_until(2990, 1, 1, 'msg')
  def test_63 = capture_subprocess_io { system 'echo hi' }.then { |o, e| assert_equal 'x', o }
  def test_64 = raise(Minitest::Assertion, 'direct')
  def test_65 = raise(NotImplementedError)
  def test_66 = raise('')
  def test_67 = assert_equal([[1, "a\nb"]], [[1, "a\nc"]])
end
