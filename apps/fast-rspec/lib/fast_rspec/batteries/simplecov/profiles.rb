# frozen_string_literal: true

module SimpleCov
  # Named configuration blocks: `SimpleCov.start 'rails'`.
  class Profiles < Hash
    def define(name, &blk)
      name = name.to_sym
      raise "SimpleCov Profile '#{name}' is already defined" if self[name]

      self[name] = blk
    end

    def load(name)
      name = name.to_sym
      raise "Could not find SimpleCov Profile called '#{name}'" unless key?(name)

      ::SimpleCov.configure(&self[name])
    end
  end
end
