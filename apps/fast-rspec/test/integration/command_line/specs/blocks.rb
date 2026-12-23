class E1 < StandardError; end
RSpec.describe 'd' do
  it('none') { expect { }.to raise_error }
  it('other') { expect { raise 'x' }.to raise_error(ArgumentError) }
  it('msg') { expect { raise E1, 'x' }.to raise_error(E1, 'y') }
  it('msg re') { expect { raise E1, 'x' }.to raise_error(E1, /y/) }
  it('not') { expect { raise E1, 'x' }.not_to raise_error }
  it('not specific') { expect { raise E1, 'x' }.not_to raise_error(E1) }
  it('any') { expect { raise E1, 'x' }.to raise_error }
  it('change') { x = 1; expect { x }.to change { x } }
  it('change by') { x = 1; expect { x += 2 }.to change { x }.by(1) }
  it('change from') { x = 1; expect { x += 2 }.to change { x }.from(0).to(3) }
  it('change to') { x = 1; expect { x += 2 }.to change { x }.from(1).to(4) }
  it('change obj') { a = []; expect { a << 1 }.to change(a, :size).by_at_least(2) }
  it('not change') { a = []; expect { a << 1 }.not_to change(a, :size) }
  it('output') { expect { puts 'a' }.to output("b\n").to_stdout }
  it('output err') { expect { warn 'a' }.to output(/b/).to_stderr }
  it('output none') { expect { }.to output.to_stdout }
  it('process') { expect { system('echo hi') }.to output("x\n").to_stdout_from_any_process }
  it('throw') { expect { throw :a, 1 }.to throw_symbol(:b) }
  it('throw arg') { expect { throw :a, 1 }.to throw_symbol(:a, 2) }
  it('throw none') { expect { }.to throw_symbol }
  it('yield') { expect { |b| b.to_proc }.to yield_control }
  it('yield args') { expect { |b| [1].each(&b) }.to yield_with_args(2) }
  it('yield succ') { expect { |b| [1, 2].each(&b) }.to yield_successive_args(2, 1) }
  it('yield no') { expect { |b| [1].each(&b) }.to yield_with_no_args }
  it('yield times') { expect { |b| [1, 2].each(&b) }.to yield_control.exactly(3).times }
  it('compound block') { x = y = 0; expect { x += 1 }.to change { x }.by(1).and change { y }.by(1) }
end
