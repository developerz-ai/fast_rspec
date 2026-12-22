# frozen_string_literal: true

require 'uri'

module FastRspec
  module Isolation
    module Databases
      # DATABASE_URL and its like, which subprocesses and connections made by hand read: in a
      # worker they lead to its clone.
      module Urls
        SCHEME = /\A(?:postgres(?:ql)?|postgis|mysql2?|trilogy|sqlite3?):/

        class << self
          # `clones` are names by what the stores call the key of a database: its adapter, host, port,
          # socket and name.
          # `clones` are names by what the stores call the key of a database: its adapter, host, port,
          # socket and name.
          def move(clones)
            ENV.each do |variable, value|
              uri = value.match?(SCHEME) && parse(value) or next
              # `sqlite3:db/test.sqlite3` has no path. In that of a server the slash is not the name's.
              part = uri.opaque ? :opaque : :path
              given = uri.public_send(part)
              address = [uri.host.to_s, uri.port.to_i]
              clones.each do |(_, host, port, _, template), clone|
                next unless [host.to_s, port.to_i] == address && [template, "/#{template}"].include?(given)

                uri.public_send(:"#{part}=", given == template ? clone : "/#{clone}")
                ENV[variable] = uri.to_s
                break
              end
            end
          end

          private

          def parse(value)
            URI.parse(value)
          rescue URI::InvalidURIError
            nil
          end
        end
      end
    end
  end
end
