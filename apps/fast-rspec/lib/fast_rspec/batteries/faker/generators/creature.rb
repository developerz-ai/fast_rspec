# frozen_string_literal: true

module Faker
  class Creature
    class Animal < Base
      fetches 'creature.animal', :name
    end

    class Bird < Base
      flexible :bird

      fetches_plural 'creature.bird', :color, :adjective, :emotional_adjective, :silly_adjective
      fetches 'creature.bird', :common_family_name, :anatomy, :anatomy_past_tense, :geo

      class << self
        def order = sample(names_by_order.keys).to_s

        # Of any order, or of the taxonomic order given.
        def common_name(tax_order = nil)
          return sample(names_by_order.values.flatten).downcase if tax_order.nil?
          raise TypeError, 'tax_order parameter must be symbolizable' unless tax_order.respond_to?(:to_sym)

          names = names_by_order.fetch(tax_order.to_sym) do
            raise ArgumentError, "#{tax_order} is not a valid taxonomic order"
          end
          sample(names).downcase
        end

        def plausible_common_name = parse('creature.bird.plausible_common_names').capitalize

        def implausible_common_name = parse('creature.bird.implausible_common_names').capitalize

        def order_with_common_name(tax_order = nil)
          tax_order ||= order
          { order: tax_order, common_name: sample(names_by_order[tax_order.to_sym]) }
        end

        private

        def names_by_order = translate('faker.creature.bird.order_common_map')
      end
    end

    class Cat < Base
      flexible :cat

      fetches 'creature.cat', :name, :breed, :registry
    end

    class Dog < Base
      flexible :dog

      fetches 'creature.dog', :name, :breed, :sound, :meme_phrase, :age, :coat_length, :size

      def self.gender = Gender.binary_type
    end

    class Horse < Base
      flexible :horse

      fetches 'creature.horse', :name, :breed
    end
  end
end
