# Not released yet

## Fixed

- Forked RSpec keeps shared resources available through all examples, including exclusive examples and failure confirmations, then runs worker `after(:suite)` hooks one worker at a time.
