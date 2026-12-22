class Real; def go(a, b: 1) = 1; def self.cls = 2; def zero = 0; end
RSpec.describe 'm' do
  it('not received') { d = double('d'); expect(d).to receive(:foo) }
  it('wrong args') { d = double('d'); expect(d).to receive(:foo).with(1, a: 2); d.foo(2, a: 3) }
  it('unexpected') { double('d').foo(1, 'x') }
  it('count') { d = double('d'); expect(d).to receive(:foo).twice; d.foo }
  it('never') { d = double('d'); expect(d).not_to receive(:foo); d.foo }
  it('spy') { d = spy('d'); d.a; expect(d).to have_received(:b) }
  it('spy args') { d = spy('d'); d.a(1); expect(d).to have_received(:a).with(2) }
  it('spy times') { d = spy('d'); d.a; expect(d).to have_received(:a).exactly(3).times }
  it('instance double') { instance_double(Real, nope: 1) }
  it('instance double args') { instance_double(Real, go: 1).go }
  it('class double') { class_double(Real).cls }
  it('real args') { r = Real.new; expect(r).to receive(:go).with(1); r.go(2) }
  it('verify partial') { allow(Real.new).to receive(:nope); expect(Real).to receive(:cls) }
  it('ordered') { d = double; expect(d).to receive(:a).ordered; expect(d).to receive(:b).ordered; d.b; d.a }
  it('any inst') { expect_any_instance_of(Real).to receive(:zero) }
  it('any inst twice') { expect_any_instance_of(Real).to receive(:zero); Real.new.zero; Real.new.zero }
  it('chain') { d = double; allow(d).to receive_message_chain('a.b' => 1); d.a.c }
  it('nil') { expect(nil).to receive(:foo) }
  it('at least') { d = double('d'); expect(d).to receive(:x).at_least(:twice); d.x }
  it('hash arg') { d = double('d'); expect(d).to receive(:x).with({ a: 1 }); d.x(a: 1) }
  it('two failures') { d = double('d'); expect(d).to receive(:x); expect(1).to eq 2 }
  it('stub const') { stub_const('Real::X', 1); expect(Real::X).to eq 2 }
  it('expired') { $d.foo if $d; $d = double('leak'); }
  it('expired 2') { $d&.foo }
  it('diff') { d = double('d'); expect(d).to receive(:x).with("a\nb\n"); d.x("a\nc\n") }
end
