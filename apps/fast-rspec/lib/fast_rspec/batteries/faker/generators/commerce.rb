# frozen_string_literal: true

module Faker
  class Business < Base
    flexible :business

    fetches_plural 'business', :credit_card_number, :credit_card_type

    def self.credit_card_expiry_date
      require 'date'
      ::Date.today + (365 * rand(1..4))
    end
  end

  class Coin < Base
    fetches 'currency', :name
    fetches 'coin', :flip
  end

  class Commerce < Base
    fetches 'commerce', :brand, :vendor, material: 'product_name.material'
    fetches 'color', color: 'name'

    class << self
      def promotion_code(digits: 6)
        adjective = fetch('commerce.promotion_code.adjective')
        "#{adjective}#{fetch('commerce.promotion_code.noun')}#{Number.number(digits: digits)}"
      end

      def department(max: 3, fixed_amount: false)
        names = sample(fetch_all('commerce.department'), fixed_amount ? max : 1 + rand(max))
        return names unless names.is_a?(Array)
        return names.first if names.size < 2

        "#{names[0...-1].join(', ')}#{fetch('separator')}#{names.last}"
      end

      def product_name
        %w[adjective material product].map { |part| fetch("commerce.product_name.#{part}") }.join(' ')
      end

      def price(range: 0..100.0, as_string: false)
        price = (rand(range) * 100).floor / 100.0
        return price unless as_string

        whole, cents = price.to_s.split('.')
        "#{whole}.#{cents.ljust(2, '0')}"
      end
    end
  end

  class CryptoCoin < Base
    COIN_NAME = 0
    ACRONYM = 1
    URL_LOGO = 2

    class << self
      def coin_name(coin: coin_array) = coin[COIN_NAME]

      def acronym(coin: coin_array) = coin[ACRONYM]

      def url_logo(coin: coin_array) = coin[URL_LOGO]

      def coin_array = fetch('crypto_coin.coin').split(',').map(&:strip)

      def coin_hash = %i[name acronym url_logo].zip(coin_array).to_h
    end
  end

  class Currency < Base
    fetches 'currency', :name, :code, :symbol
  end

  class Finance < Base
    CREDIT_CARD_TYPES = %i[visa mastercard discover american_express diners_club jcb switch solo dankort maestro
                           forbrugsforeningen laser].freeze
    MARKET_LIST = %i[nyse nasdaq].freeze

    fetches 'finance', :stock_market

    class << self
      # The template's "L" stands for the Luhn digit.
      def credit_card(*types)
        type = sample(types.empty? ? CREDIT_CARD_TYPES : types)
        template = numerify(fetch("finance.credit_card.#{type}"))
        template.gsub('L', Checksums.luhn(template.delete('^0-9')).to_s)
      end

      def vat_number(country: 'BR')
        numerify(fetch("finance.vat_number.#{country}"))
      rescue FastRspec::Batteries::Faker::Translations.missing
        raise ArgumentError, "Could not find vat number for #{country}"
      end

      def vat_number_keys = translate('faker.finance.vat_number').keys

      def ticker(*markets)
        market = sample(markets.empty? ? MARKET_LIST : markets)
        fetch("finance.ticker.#{market}")
      rescue FastRspec::Batteries::Faker::Translations.missing
        raise ArgumentError, "Could not find market named #{market}"
      end

      def condominium_fiscal_code(country: 'IT') = numerify(fetch("finance.condominium_fiscal_code.#{country}"))
    end
  end

  class Stripe < Base
    class << self
      def valid_card(card_type: nil)
        fetch_choice('stripe.valid_cards', card_type) { |cards| choice_error('Valid', cards) }
      end

      def valid_token(card_type: nil)
        fetch_choice('stripe.valid_tokens', card_type) { |tokens| choice_error('Valid', tokens) }
      end

      def invalid_card(card_error: nil)
        fetch_choice('stripe.invalid_cards', card_error) { |errors| choice_error('Invalid', errors) }
      end

      def month = format('%02d', rand_in_range(1, 12))

      def year
        next_year = ::Time.now.year + 1
        rand_in_range(next_year, next_year + 5).to_s
      end

      def ccv(card_type: nil)
        (card_type.to_s == 'amex' ? rand_in_range(1000, 9999) : rand_in_range(100, 999)).to_s
      end

      private

      def choice_error(kind, choices)
        "#{kind} credit cards argument can be left blank or include #{choices.join(', ')}"
      end
    end
  end

  class Subscription < Base
    fetches_plural 'subscription', :plan, :payment_method, :subscription_term, :payment_term
    fetches 'subscription', status: 'statuses'
  end
end
