class Inner < StandardError; end
def lib_error; raise Inner, "inner\nmsg"; end
RSpec.describe 'causes' do
  it('one') { begin; lib_error; rescue => e; raise ArgumentError, 'outer'; end }
  it('two') { begin; begin; raise 'a'; rescue; raise 'b'; end; rescue; raise 'c'; end }
  it('same') { begin; raise 'a'; rescue => e; raise e; end }
  it('nil bt') { begin; raise 'a'; rescue; raise RuntimeError.new('z'); end }
  it('explicit nil') { begin; raise 'a'; rescue; raise 'q', cause: nil; end }
  it('in expectation') { begin; raise 'a'; rescue; expect(1).to eq 2; end }
  it('empty message') { raise '' }
  it('nil message') { raise StandardError.new(nil) }
  it('class only') { raise Inner }
  it('anonymous') { raise Class.new(StandardError), 'anon' }
  it('no backtrace') { e = RuntimeError.new('nobt'); def e.backtrace = nil; raise e }
  it('foreign backtrace') { e = RuntimeError.new('fbt'); e.set_backtrace(['/nowhere/x.rb:1:in `y\'', '/nowhere/z.rb:3']); raise e }
  it('message raises') { e = RuntimeError.new; def e.message = raise('bad message'); raise e }
  it('message nil') { e = RuntimeError.new; def e.message = nil; raise e }
  it('detailed') { e = RuntimeError.new('det'); def e.detailed_message(highlight: false, **) = "detailed text #{highlight}"; raise e }
  it('did you mean') { [].frist }
  it('did you mean const') { Strin }
  it('key error') { { foo: 1 }.fetch(:fo) }
  it('no matching pattern') { case { a: 1 }; in { a: String } then 1; end }
  it('zero div') { 1 / 0 }
  it('frozen') { 'a'.freeze << 'b' }
  it('syntax') { eval('1 +') }
  it('load') { require 'nope_nope' }
  it('script') { raise NotImplementedError, 'ni' }
  it('exception') { raise Exception, 'bare' }
  it('nomemory') { raise NoMemoryError, 'mem' }
  it('timeout') { require 'timeout'; Timeout.timeout(0.01) { sleep 1 } }
  it('multi line expr') {
    expect(
      [1,
       2]
    ).to eq(
      [1]
    )
  }
  it('do block') do
    expect { raise 'x' }.to raise_error do |e|
      expect(e.message).to eq 'y'
    end
  end
  it('heredoc') { expect(<<~X).to eq 'x' }
    text
  X
end
