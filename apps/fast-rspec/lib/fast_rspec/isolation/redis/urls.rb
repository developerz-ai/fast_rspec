# frozen_string_literal: true

require 'uri'

module FastRspec
  module Isolation
    module Redis
      # The Redis URLs in the environment, where the subprocesses of a test look for the server.
      # They get the worker's own database there. In the worker itself that number stands for the
      # database the URL named before, whether a client gets the URL or the parts of it.
      class Urls
        URL = %r{\Arediss?://}
        # Where a server has too few databases, the URLs for two of the app's lead subprocesses to
        # one. A fragment, which clients ignore, tells them apart in the worker.
        MARK = 'fast_rspec:'

        def self.any? = ENV.any? { |_name, value| value.match?(URL) }

        # The app's databases that are known before there are workers.
        attr_reader :databases

        def initialize(clients)
          @client = clients.first
          @variables = @client ? parse : {}
          # Only forked workers have to agree on them.
          used = FastRspec.configuration.pool == :fork ? clients.flat_map(&:used) : []
          @servers = [@variables['REDIS_URL']&.first, *used.map(&:first)].compact.uniq
          @databases = (@variables.values.map(&:last) + used.map(&:last).sort).uniq
          @moved = {}
        end

        # The app may have nothing to do with some of the servers: those are left alone, for as long
        # as it does not connect to them.
        def move_to(servers)
          @variables.each do |name, (server, _database)|
            servers.share(server) { @client.link_to(ENV.fetch(name)) } if @servers.include?(server)
          rescue *Redis.errors => e
            Isolation.debug("#{name} is left as it is: #{e.message}")
          end
        end

        def move(server, share)
          @variables.each { |name, (its, database)| move_variable(name, share, database) if its == server }
        end

        def meant(given)
          url_or_number = given.to_s
          marked = url_or_number[/##{MARK}(\d+)\z/o, 1]
          marked ? marked.to_i : @moved[url_or_number[%r{\A(?:\w+://[^/]*/)?(\d+)(?:[?#]|\z)}, 1].to_i]
        end

        private

        # The one that clients take by default comes first.
        def parse
          urls = ENV.select { |_name, value| value.match?(URL) }.sort_by { |name, _url| name == 'REDIS_URL' ? 0 : 1 }
          urls.filter_map do |name, url|
            [name, @client.address(url)]
          rescue ArgumentError, URI::InvalidURIError
            nil # nothing a client could use either
          end.to_h
        end

        def move_variable(name, share, database)
          slot = share.slot(database)
          return unless slot && share.main

          @moved[slot.number] = database unless slot.namespace
          ENV[name] = with_database(ENV.fetch(name), slot.namespace ? share.main : slot.number,
                                    slot.namespace && "#{MARK}#{database}")
        end

        def with_database(url, number, mark)
          uri = URI.parse(url)
          uri.path = "/#{number}"
          uri.fragment = mark
          uri.to_s
        end
      end
    end
  end
end
