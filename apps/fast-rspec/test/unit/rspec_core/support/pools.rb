# frozen_string_literal: true

module RSpecCore
  # The same specs on processes and on threads.
  module Pools
    POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

    private

    def workers(pool) = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => pool }

    # Four groups; `i` is the number of the group.
    def groups(body) = "4.times { |i| RSpec.describe(\"g\#{i}\") { #{body} } }"

    def each_pool(spec, *args, clashes: false, **)
      POOLS.each { |pool| yield run_spec(spec, *args, env: workers(pool), clashes: clashes, **) }
    end
  end
end
