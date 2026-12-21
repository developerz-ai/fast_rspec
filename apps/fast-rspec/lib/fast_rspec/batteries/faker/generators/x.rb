# frozen_string_literal: true

require 'time'

module Faker
  # Responses of the X (Twitter) API, version 2.
  class X < Base
    MAX_ID = 9_223_372_036_854_775_807
    private_constant :MAX_ID

    # Values are drawn as the literals are evaluated, top to bottom: reordering keys changes
    # what a seed gives.
    class << self
      def user
        author_id = id.to_s
        {
          data: [{ author_id: author_id, id: id.to_s, text: Lorem.sentence }],
          includes: { users: [user_item(author_id)] }
        }
      end

      def tweet(include_media: false, include_user: false)
        item = tweet_item
        includes = {}
        if include_media
          media_key = id.to_s
          includes[:media] = media(media_key)
          item[:attachments] = { media_keys: [media_key] }
        end
        includes[:users] = user[:includes][:users] if include_user
        includes.empty? ? { data: [item] } : { data: [item], includes: includes }
      end

      def screen_name = Internet.username(specifier: nil, separators: ['_'])[0...20]

      private

      def id = rand(1..MAX_ID)

      def created_at = Date.between(from: '2006-03-21', to: ::Date.today).to_time.utc.iso8601(3)

      def url = "https://t.co/#{Lorem.characters(number: 10)}"

      def rarely = Boolean.boolean(true_ratio: 0.1)

      def user_item(author_id)
        {
          public_metrics: { followers_count: rand(1..1_000), following_count: rand(1..200),
                            tweet_count: rand(1..10_000), listed_count: rand(1..1_000) },
          username: screen_name,
          pinned_tweet_id: id.to_s,
          entities: user_entities,
          description: Lorem.sentence,
          name: Name.name,
          verified: rarely,
          location: Internet.public_ip_v4_address,
          id: author_id,
          protected: rarely,
          url: url,
          profile_image_url: Avatar.image(slug: id, size: '48x48'),
          created_at: created_at
        }
      end

      def tweet_item
        conversation_id = id.to_s
        {
          id: conversation_id,
          text: Lorem.sentence,
          lang: sample(%w[en fr es pt it ja]),
          conversation_id: conversation_id,
          created_at: created_at,
          author_id: id.to_s,
          public_metrics: { retweet_count: rand(1..100), reply_count: rand(1..20), like_count: rand(1..25),
                            quote_count: rand(1..10) },
          possibly_sensitive: rarely,
          entities: tweet_entities
        }
      end

      def user_entities
        entities = tweet_entities
        { url: { urls: entities[:urls] }, description: { hashtags: entities[:hashtags] } }
      end

      def tweet_entities
        expanded_url = Internet.url(host: 'example.com')
        {
          urls: [{ start: 0, end: 5, url: url, expanded_url: expanded_url,
                   display_url: expanded_url.delete_prefix('http://') }],
          hashtags: [{ start: 0, end: 5, tag: Lorem.word.capitalize }]
        }
      end

      def media(media_key)
        preview = LoremFlickr.image(size: '1064x600')
        [{ height: rand(1..1000), media_key: media_key, type: 'photo', preview_image_url: preview,
           width: rand(1..2000), alt_text: Lorem.sentence }]
      end
    end
  end
end
