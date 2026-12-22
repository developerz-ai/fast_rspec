class SetupTest < Minitest::Test; def setup = raise('setup'); def test_a = pass; def teardown = raise('teardown'); end
class TeardownTest < Minitest::Test; def test_a = pass; def test_b = assert(false); def teardown = raise('teardown'); end
class TeardownFail < Minitest::Test; def test_a = pass; def teardown = assert_equal(1, 2); end
class SkipSetup < Minitest::Test; def setup = skip('all'); def test_a = pass; def teardown = raise('after skip'); end
class AfterT < Minitest::Test; def before_setup = (super; raise 'bs'); def test_a = pass; def after_teardown = raise('at'); end
