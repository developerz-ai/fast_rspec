# Not released yet

## Fixed

- Forked RSpec keeps shared resources available through all examples, including exclusive examples and failure confirmations, then runs worker `after(:suite)` hooks one worker at a time.
- Deferred teardown reserves distinct `TEST_ENV_NUMBER` values for replacement processes. It bounds live generations to twice the requested worker count, reporting an error with a serial-run instruction if another fresh process would exceed that budget. Impact recording retains immediate teardown for its single-unit processes.
- First Ctrl-C waits for running examples and suite cleanup without a deadline. Cancellation releases parked cleanup concurrently within the shutdown window, and parked workers clean up if their parent disconnects.
- Deferred failure confirmations reuse a dedicated worker, so several failures do not exhaust the live-process budget. Its suite cleanup still waits for the final example; later confirmations share the state left by earlier ones.
