# frozen_string_literal: true

require 'digest'

module FastRspec
  module Isolation
    module Redis
      # Scripts, those of the app and ours. A script may make up names of keys, besides those that it
      # is given in KEYS, and call FLUSHDB. So it gets a `redis` that prefixes keys itself.
      class Scripts
        COMMANDS = %w[EVAL EVALSHA EVAL_RO EVALSHA_RO SCRIPT].freeze

        # KEYS is a command that servers are often told to forget. SCAN may name a key twice.
        MATCHING = <<~LUA
          local function matching(redis, pattern)
            local cursor, seen, found = '0', {}, {}
            repeat
              local page = redis.call('SCAN', cursor, 'MATCH', pattern, 'COUNT', 1000)
              cursor = page[1]
              for _, key in ipairs(page[2]) do
                if not seen[key] then seen[key] = true; found[#found + 1] = key end
              end
            until cursor == '0'
            return found
          end
        LUA

        # Takes the prefix from the end of ARGV. Which arguments are keys the server knows, as for
        # KeyPositions. In one line, in front of the first of the script: error messages count them.
        WRAPPER = <<~LUA.tr("\n", ' ').squeeze(' ')
          local redis = (function(real)
            #{MATCHING}
            local prefix, specs = table.remove(ARGV), {}
            local first = {BLPOP = 1, BRPOP = 1, BZPOPMIN = 1, BZPOPMAX = 1, LMPOP = 1, ZMPOP = 1}
            local function bare(key) return string.sub(key, #prefix + 1) end
            local function bares(keys)
              for i, key in ipairs(keys) do keys[i] = bare(key) end
              return keys
            end
            local function own(pattern) return matching(real, prefix .. pattern) end
            local function spec(name, sub)
              local info = real.call('COMMAND', 'INFO', name)[1]
              local parts = info and info[10] and #info[10] > 0 and sub
              if parts then info = real.call('COMMAND', 'INFO', name .. '|' .. sub)[1] end
              local found = {first = 0, parts = parts}
              if info then
                found = {first = info[4], last = info[5], step = info[6], parts = parts}
                for i, flag in pairs(info[3].set or info[3]) do
                  if type(i) ~= 'number' then flag = i end
                  if (flag.ok or flag) == 'movablekeys' then found.movable = true end
                  if (flag.ok or flag) == 'pubsub' then found.first = 0 end
                end
              end
              return found
            end
            local function asked(args)
              local keys, given, texts, seen, found = real.pcall('COMMAND', 'GETKEYS', unpack(args)), {}, {}, {}, {false}
              if keys.err and not (string.find(keys.err, 'no key arg') or string.find(keys.err, 'Invalid')) then
                error('cannot tell which arguments of ' .. args[1] .. ' are keys: ' .. keys.err)
              end
              for _, key in ipairs(keys) do given[key] = (given[key] or 0) + 1 end
              for i = 2, #args do
                texts[i] = tostring(args[i])
                seen[texts[i]] = (seen[texts[i]] or 0) + 1
              end
              for i = 2, #args do
                found[i] = seen[texts[i]] <= (given[texts[i]] or 0)
                if given[texts[i]] and not found[i] then
                  local probe = {unpack(args)}
                  probe[i] = 'fast_rspec:probe'
                  for _, key in ipairs(real.pcall('COMMAND', 'GETKEYS', unpack(probe))) do
                    if key == probe[i] then found[i] = true end
                  end
                end
              end
              return found
            end
            local function rename(name, args)
              specs[name] = specs[name] or spec(name, args[2])
              local found = specs[name]
              if found.parts then found = spec(name, args[2]) end
              if found.movable then
                for i, key in ipairs(asked(args)) do if key then args[i] = prefix .. args[i] end end
              elseif found.first > 0 then
                local last = found.last < 0 and #args + found.last + 1 or math.min(found.last + 1, #args)
                for i = found.first + 1, last, found.step do args[i] = prefix .. args[i] end
              end
              if name == 'SORT' or name == 'SORT_RO' then
                for i = 3, #args - 1 do
                  local option = string.upper(args[i])
                  if (option == 'BY' or option == 'GET') and string.find(args[i + 1], '*', 1, true) then
                    args[i + 1] = prefix .. args[i + 1]
                  end
                end
              end
            end
            local function empty() for _, key in ipairs(own('*')) do real.call('DEL', key) end end
            local function flushing(flush)
              return function(how, args)
                local option = string.upper(args[2] or 'SYNC')
                if #args > 2 or option ~= 'SYNC' and option ~= 'ASYNC' then
                  return how('SET', prefix, '', 'as wrong as this')
                end
                flush()
                return real.status_reply('OK')
              end
            end
            local keyspace = {
              KEYS = function(how, args)
                if #args ~= 2 then return how(unpack(args)) end
                return bares(own(args[2]))
              end,
              DBSIZE = function() return #own('*') end,
              RANDOMKEY = function()
                local keys = own('*')
                return keys[1] and bare(keys[1]) or false
              end,
              FLUSHDB = flushing(empty),
              FLUSHALL = flushing(function()
                local mark, here = prefix .. 'fast_rspec:here'
                real.call('SET', mark, '')
                for database in string.gmatch(real.call('INFO', 'keyspace'), 'db(%d+):') do
                  real.call('SELECT', database)
                  if real.call('EXISTS', mark) == 1 then here = database end
                  empty()
                end
                real.call('SELECT', here)
              end),
              SCAN = function(how, args)
                local match
                if #args < 2 then return how(unpack(args)) end
                for i = 3, #args - 1, 2 do if string.upper(args[i]) == 'MATCH' then match = i + 1 end end
                if match then
                  args[match] = prefix .. args[match]
                else
                  args[#args + 1] = 'MATCH'; args[#args + 1] = prefix .. '*'
                end
                local reply = how(unpack(args))
                if reply[2] then bares(reply[2]) end
                return reply
              end
            }
            local function through(how)
              return function(...)
                local args = {...}
                local name = string.upper(tostring(args[1]))
                if keyspace[name] then return keyspace[name](how, args) end
                rename(name, args)
                local reply = how(unpack(args))
                if type(reply) == 'table' then
                  if first[name] and reply[1] then reply[1] = bare(reply[1]) end
                  if string.sub(name, 1, 5) == 'XREAD' then
                    for _, stream in ipairs(reply) do stream[1] = bare(stream[1]) end
                    if reply.map then
                      local streams = {}
                      for key, entries in pairs(reply.map) do streams[bare(key)] = entries end
                      reply.map = streams
                    end
                  end
                end
                return reply
              end
            end
            return setmetatable({call = through(real.call), pcall = through(real.pcall)}, {__index = real})
          end)(redis)
          local server = redis
        LUA

        RUN = 'return redis.call(unpack(ARGV))'

        # What it takes to keep the keys of workers apart, given the name of one.
        REQUIREMENTS = <<~LUA
          redis.call('EXISTS', ARGV[1])
          redis.call('SCAN', '0', 'COUNT', 1)
          redis.call('TIME')
          if #redis.call('COMMAND', 'GETKEYS', 'ZUNIONSTORE', 'a', '2', 'b', 'c') ~= 3 then
            return redis.error_reply('ERR it does not know which arguments of a command are keys')
          end
        LUA

        # For FLUSHALL. Goes by the entries as well, for a process that a test forked may have been the
        # first to use a database; and not by them alone, for somebody else may have flushed them away.
        EMPTY = <<~LUA.freeze
          #{MATCHING}
          local prefix, list, known = ARGV[1], ARGV[2], {}
          for i = 3, #ARGV do known[ARGV[i]] = true end
          for database in string.gmatch(redis.call('INFO', 'keyspace'), 'db(%d+):') do
            redis.call('SELECT', database)
            if known[database] or redis.call('ZSCORE', list, prefix) then
              for _, key in ipairs(matching(redis, prefix .. '*')) do redis.call('DEL', key) end
            end
          end
          return redis.status_reply('OK')
        LUA

        # Keys that both databases have must not meet on the way: one side travels under other names,
        # which carry the prefix as well.
        SWAP = <<~LUA.freeze
          #{MATCHING}
          local prefix, one, other = unpack(ARGV)
          redis.call('SELECT', other)
          if tonumber(one) == tonumber(other) then return redis.status_reply('OK') end
          local theirs = matching(redis, prefix .. '*')
          redis.call('SELECT', one)
          for _, key in ipairs(matching(redis, prefix .. '*')) do
            redis.call('RENAME', key, prefix .. 'swap:' .. key)
            redis.call('MOVE', prefix .. 'swap:' .. key, other)
          end
          redis.call('SELECT', other)
          for _, key in ipairs(theirs) do redis.call('MOVE', key, one) end
          for _, key in ipairs(matching(redis, prefix .. 'swap:' .. prefix .. '*')) do
            redis.call('RENAME', key, string.sub(key, #prefix + 6))
          end
          return redis.status_reply('OK')
        LUA

        # No script has this digest.
        UNKNOWN = '0' * 40

        # By the digest the app knows a script by, that of the script the server has.
        @digests = {}
        @lock = Mutex.new

        class << self
          def emptying(prefix, databases) = ['EVAL', EMPTY, '0', prefix, Namespace::LIST, *databases.map(&:to_s)]

          def swapping(prefix, one, other) = ['EVAL', SWAP, '0', prefix, one, other]

          # The script to send. A `#!lua` line has to stay the first.
          def wrap(script)
            interpreter = script[/\A#!.*\n/].to_s
            wrapped = "#{interpreter}#{WRAPPER} #{script.delete_prefix(interpreter)}"
            digest = Digest::SHA1.hexdigest(script)
            @lock.synchronize { @digests[digest] ||= Digest::SHA1.hexdigest(wrapped) }
            wrapped
          end

          # Of a script that was loaded before there were workers, or by somebody else, there is only
          # the digest. Clients send the script itself when the server says that it has none.
          def digest(given) = @lock.synchronize { @digests.fetch(given.downcase, UNKNOWN) }
        end

        def initialize(prefix)
          @prefix = prefix
        end

        # A command of the keyspace, as a script.
        def running(command) = ['EVAL', "#{WRAPPER} #{RUN}", '0', *command, @prefix]

        # Returns the reply that the app expects instead of the server's, if there is one.
        def apply(name, command)
          return manage(command) if name == 'SCRIPT'
          # The server will say what is missing. The prefix must not pass for the last of the keys.
          return if command.size < 3 || command[2].to_i > command.size - 3

          command[1] = name.start_with?('EVALSHA') ? Scripts.digest(command[1]) : Scripts.wrap(command[1])
          command << @prefix
          nil
        end

        private

        def manage(command)
          case command[1]
          when /\Aload\z/i
            script = command[2] or return
            command[2] = Scripts.wrap(script)
            Digest::SHA1.hexdigest(script)
          when /\Aexists\z/i
            command.map!.with_index { |argument, index| index < 2 ? argument : Scripts.digest(argument) }
            nil
          end
        end
      end
    end
  end
end
