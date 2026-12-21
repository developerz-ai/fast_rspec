# frozen_string_literal: true

require 'time'

module Faker
  # Auth hashes as each provider's OmniAuth strategy returns them.
  class Omniauth < Base
    attr_reader :name, :first_name, :last_name, :email

    def initialize(name: nil, email: nil)
      super()
      @name = name || "#{Name.first_name} #{Name.last_name}"
      @email = email || Internet.email(name: self.name)
      @first_name, @last_name = self.name.split
    end

    # Values are drawn as the literals are evaluated, top to bottom: reordering keys changes
    # what a seed gives.
    class << self
      def google(name: nil, email: nil, uid: Number.number(digits: 9).to_s)
        auth = new(name: name, email: email)
        {
          provider: 'google_oauth2',
          uid: uid,
          info: { name: auth.name, first_name: auth.first_name, last_name: auth.last_name, email: auth.email,
                  image: image },
          credentials: { token: Crypto.md5, refresh_token: Crypto.md5, expires_at: timestamp, expires: true },
          extra: { raw_info: google_raw_info(auth, uid), id_info: google_id_info(auth, uid) }
        }
      end

      def facebook(name: nil, email: nil, username: nil, uid: Number.number(digits: 7).to_s)
        auth = new(name: name, email: email)
        username ||= "#{auth.first_name.downcase[0]}#{auth.last_name.downcase}"
        {
          provider: 'facebook',
          uid: uid,
          info: { email: auth.email, name: auth.name, first_name: auth.first_name, last_name: auth.last_name,
                  image: image, verified: random_boolean },
          credentials: { token: Crypto.md5, expires_at: timestamp, expires: true },
          extra: { raw_info: facebook_raw_info(auth, uid, username) }
        }
      end

      def twitter(name: nil, nickname: nil, uid: Number.number(digits: 6).to_s)
        auth = new(name: name)
        nickname ||= auth.name.downcase.delete(' ')
        location = city_state
        description = Lorem.sentence
        {
          provider: 'twitter',
          uid: uid,
          info: { nickname: nickname, name: auth.name, location: location, image: image, description: description,
                  urls: { Website: nil, Twitter: "https://twitter.com/#{nickname}" } },
          credentials: { token: Crypto.md5, secret: Crypto.md5 },
          extra: { access_token: '', raw_info: twitter_raw_info(auth, uid, location, description) }
        }
      end

      def linkedin(name: nil, email: nil, uid: Number.number(digits: 6).to_s)
        auth = new(name: name, email: email)
        location = city_state
        description = Lorem.sentence
        token = Crypto.md5
        secret = Crypto.md5
        industry = Commerce.department
        url = "http://www.linkedin.com/in/#{auth.first_name.downcase}#{auth.last_name.downcase}"
        {
          provider: 'linkedin',
          uid: uid,
          info: { name: auth.name, email: auth.email, nickname: auth.name, first_name: auth.first_name,
                  last_name: auth.last_name, location: location, description: description, image: image,
                  phone: PhoneNumber.phone_number, headline: description, industry: industry,
                  urls: { public_profile: url } },
          credentials: { token: token, secret: secret },
          extra: { access_token: linkedin_access_token(token, secret),
                   raw_info: linkedin_raw_info(auth, uid, headline: description, industry: industry, url: url) }
        }
      end

      def github(name: nil, email: nil, uid: Number.number(digits: 8).to_s)
        auth = new(name: name, email: email)
        login = auth.name.downcase.tr(' ', '-')
        {
          provider: 'github',
          uid: uid,
          info: { nickname: login, email: auth.email, name: auth.name, image: image,
                  urls: { GitHub: "https://github.com/#{login}" } },
          credentials: { token: Crypto.md5, expires: false },
          extra: { raw_info: github_links(login, uid).merge(github_profile(auth)) }
        }
      end

      def apple(name: nil, email: nil, uid: nil)
        uid ||= [Number.number(digits: 6), Number.hexadecimal(digits: 32), Number.number(digits: 4)].join('.')
        auth = new(name: name, email: email)
        {
          provider: 'apple',
          uid: uid,
          info: { sub: uid, email: auth.email, first_name: auth.first_name, last_name: auth.last_name },
          credentials: { token: Crypto.md5, refresh_token: Crypto.md5, expires_at: timestamp, expires: true },
          extra: { raw_info: { iss: 'https://appleid.apple.com', aud: 'CLIENT_ID', exp: timestamp, iat: timestamp,
                               sub: uid, at_hash: Crypto.md5, auth_time: timestamp, email: auth.email,
                               email_verified: true } }
        }
      end

      def auth0(name: nil, email: nil, uid: nil)
        uid ||= "auth0|#{Number.hexadecimal(digits: 24)}"
        auth = new(name: name, email: email)
        {
          provider: 'auth0',
          uid: uid,
          info: { name: uid, nickname: auth.name, email: auth.email, image: image },
          credentials: { expires_at: timestamp, expires: true, token_type: 'Bearer', id_token: Crypto.sha256,
                         token: Crypto.md5, refresh_token: Crypto.md5 },
          extra: { raw_info: { email: auth.email, email_verified: true, iss: 'https://auth0.com/', sub: uid,
                               aud: 'Auth012345', iat: timestamp, exp: timestamp } }
        }
      end

      private

      def google_raw_info(auth, uid)
        {
          sub: uid, email: auth.email, email_verified: random_boolean.to_s, name: auth.name,
          given_name: auth.first_name, family_name: auth.last_name, profile: "https://plus.google.com/#{uid}",
          picture: image, gender: gender, birthday: Date.backward(days: 36_400).strftime('%Y-%m-%d'), locale: 'en',
          hd: "#{Company.name.downcase}.com"
        }
      end

      def google_id_info(auth, uid)
        {
          iss: 'accounts.google.com', at_hash: Crypto.md5, email_verified: true,
          sub: Number.number(digits: 28).to_s, azp: 'APP_ID', email: auth.email, aud: 'APP_ID', iat: timestamp,
          exp: timestamp, openid_id: "https://www.google.com/accounts/o8/id?id=#{uid}"
        }
      end

      def facebook_raw_info(auth, uid, username)
        {
          id: uid, name: auth.name, first_name: auth.first_name, last_name: auth.last_name,
          link: "http://www.facebook.com/#{username}", username: username,
          location: { id: Number.number(digits: 9).to_s, name: city_state }, gender: gender, email: auth.email,
          timezone: timezone, locale: 'en_US', verified: random_boolean, updated_time: Time.backward.iso8601
        }
      end

      # A flat literal of random values; splitting it would only hide the order of the draws.
      def twitter_raw_info(auth, uid, location, description) # rubocop:disable Metrics/AbcSize
        {
          name: auth.name, listed_count: random_number_from_range(1..10),
          profile_sidebar_border_color: Color.hex_color, url: nil, lang: 'en',
          statuses_count: random_number_from_range(1..1000), profile_image_url: image,
          profile_background_image_url_https: image, location: location, time_zone: Address.city,
          follow_request_sent: random_boolean, id: uid, profile_background_tile: random_boolean,
          profile_sidebar_fill_color: Color.hex_color, followers_count: random_number_from_range(1..10_000),
          default_profile_image: random_boolean, screen_name: '', following: random_boolean, utc_offset: timezone,
          verified: random_boolean, favourites_count: random_number_from_range(1..10),
          profile_background_color: Color.hex_color, is_translator: random_boolean,
          friends_count: random_number_from_range(1..10_000), notifications: random_boolean,
          geo_enabled: random_boolean, profile_background_image_url: image, protected: random_boolean,
          description: description, profile_link_color: Color.hex_color,
          created_at: Time.backward.strftime('%a %b %d %H:%M:%S %z %Y'), id_str: uid,
          profile_image_url_https: image, default_profile: random_boolean,
          profile_use_background_image: random_boolean, entities: { description: { urls: [] } },
          profile_text_color: Color.hex_color, contributors_enabled: random_boolean
        }
      end

      def linkedin_access_token(token, secret)
        {
          token: token, secret: secret, consumer: nil,
          params: { oauth_token: token, oauth_token_secret: secret, oauth_expires_in: timestamp,
                    oauth_authorization_expires_in: timestamp },
          response: nil
        }
      end

      def linkedin_raw_info(auth, uid, headline:, industry:, url:)
        {
          firstName: auth.first_name, headline: headline, id: uid, industry: industry, lastName: auth.last_name,
          location: { country: { code: Address.country_code.downcase }, name: city_state.split(', ').first },
          pictureUrl: image, publicProfileUrl: url
        }
      end

      def github_links(login, uid)
        api = "https://api.github.com/users/#{login}"
        {
          login: login, id: uid, avatar_url: image, gravatar_id: '', url: api,
          html_url: "https://github.com/#{login}", followers_url: "#{api}/followers",
          following_url: "#{api}/following{/other_user}", gists_url: "#{api}/gists{/gist_id}",
          starred_url: "#{api}/starred{/owner}{/repo}", subscriptions_url: "#{api}/subscriptions",
          organizations_url: "#{api}/orgs", repos_url: "#{api}/repos", events_url: "#{api}/events{/privacy}",
          received_events_url: "#{api}/received_events", type: 'User'
        }
      end

      def github_profile(auth)
        {
          site_admin: random_boolean, name: auth.name, company: nil, blog: nil, location: city_state,
          email: auth.email, hireable: nil, bio: nil, public_repos: random_number_from_range(1..1000),
          public_gists: random_number_from_range(1..1000), followers: random_number_from_range(1..1000),
          following: random_number_from_range(1..1000), created_at: Time.backward(days: 36_400).iso8601,
          updated_at: Time.backward(days: 2).iso8601
        }
      end

      def timestamp = Time.forward.to_i

      def gender = sample(%w[male female])

      def timezone = sample((-12..12).to_a)

      def image = Placeholdit.image

      def city_state = "#{Address.city}, #{Address.state}"

      def random_number_from_range(range) = sample(range.to_a)

      def random_boolean = sample([true, false])
    end
  end
end
