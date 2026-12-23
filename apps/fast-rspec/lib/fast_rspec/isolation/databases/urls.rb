# frozen_string_literal: true

require 'uri'

module FastRspec
  module Isolation
    module Databases
      # DATABASE_URL and its like, which subprocesses and connections made by hand read: in a
      # worker they lead to its clone.
      module Urls
        FORMAT = %r{\A(?<scheme>#{Regexp.union(ENGINES.keys)}):(?<slashes>//(?<authority>[^/?\#]*))?
                    (?<path>[^?\#]*)(?<rest>.*)\z}mx
        # Where a server is unless something else is said. A path is a socket, or its directory.
        HERE = %r{\A(?:|localhost|127\.0\.0\.1|\[?::1\]?|/.*)\z}
        PORTS = { Postgresql: 5432, Mysql: 3306 }.freeze

        # What a URL says. Rails takes from database.yml what it does not say.
        Url = Struct.new(:engine, :host, :port, :database)

        class << self
          # `clones` are names by what the stores call the key of a database: its adapter, host, port,
          # socket and name.
          def move(clones)
            ENV.to_h.each do |variable, value|
              url = lead(variable, value, clones)
              ENV[variable] = url if url
            end
            name = lead_libpq(ENV, clones)
            ENV['PGDATABASE'] = name if name
          end

          # libpq's own variables, which together say what a URL does. What database.yml leaves out is
          # taken from them, too: without a name there, this one is meant, on any server.
          def lead_libpq(variables, clones)
            name = variables['PGDATABASE'].to_s
            return if name.empty?

            url = Url.new(:Postgresql, variables['PGHOST'] || 'localhost', variables['PGPORT'] || '5432', name)
            clones.find do |(adapter, host, port, socket, template), _name|
              ENGINES[adapter] == :Postgresql &&
                (template.to_s.empty? ||
                 leads_to?(url, [adapter, host || url.host, port || url.port, socket, template]))
            end&.last
          end

          # The URL that a worker needs in a variable, or nil where that leads to none of the databases.
          def lead(variable, value, clones)
            parts = value.valid_encoding? && value.match(FORMAT) or return
            url = read(parts)
            found = clones.select { |key, _name| url.engine == ENGINES[key.first] && leads_to?(url, key) }
            # Rails takes a name from database.yml, too. With several databases it need not be this one.
            return if found.empty? || (url.database.empty? && !(variable.end_with?('DATABASE_URL') && found.one?))

            write(parts, *found.first)
          end

          private

          def read(parts)
            engine = ENGINES.fetch(parts[:scheme])
            return Url.new(engine, nil, nil, "#{parts[:authority]}#{parts[:path]}") if engine == :SQLite

            host, port = parts[:authority].to_s[/[^@]*\z/].match(/\A(.*?)(?::(\d*))?\z/m).captures
            options = parts[:rest].scan(/[?&](host|port|socket|dbname)=([^&#]*)/).to_h
            name = options['dbname'] if engine == :Postgresql # libpq's, which goes before the path
            Url.new(engine, decode(options['socket'] || options['host'] || host), (options['port'] || port).to_s,
                    decode(name || parts[:path].delete_prefix('/')))
          end

          def leads_to?(url, key)
            _, host, port, socket, template = key
            return false if url.engine == :SQLite && SQLite.memory?(url.database) # each process has its own
            return SQLite.path(url.database) == SQLite.path(template) if url.engine == :SQLite
            return false unless ['', template].include?(url.database)

            ['', (port || PORTS[url.engine]).to_s].include?(url.port) && same_host?(url.host, (socket || host).to_s)
          end

          # Two sockets may well be of two servers.
          def same_host?(given, host)
            return true if given.empty? || given == host

            both = [given, host]
            both.all?(HERE) && !both.all? { |name| name.start_with?('/') }
          end

          def write(parts, key, name)
            address = parts[:slashes]
            rest = parts[:rest]
            if ENGINES.fetch(parts[:scheme]) == :SQLite
              as_given = "#{parts[:authority]}#{parts[:path]}" == key.last
              address &&= '//'
              path = as_given ? name : SQLite.path(name)
            else
              path = "/#{URI.encode_uri_component(name)}"
              rest = rest.gsub(/(?<=[?&]dbname=)[^&#]*/) { path.delete_prefix('/') }
            end
            "#{parts[:scheme]}:#{address}#{path}#{rest}"
          end

          def decode(text) = URI.decode_uri_component(text)
        end
      end
    end
  end
end
