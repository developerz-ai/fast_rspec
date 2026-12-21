# frozen_string_literal: true

module Faker
  class Music < Base
    NOTE_LETTERS = %w[C D E F G A B].freeze
    ACCIDENTAL_SIGNS = ['b', '#', ''].freeze
    KEY_TYPES = ['', 'm'].freeze
    CHORD_TYPES = ['', 'maj', '6', 'maj7', 'm', 'm7', '-7', '7', 'dom7', 'dim', 'dim7', 'm7b5'].freeze

    fetches_plural 'music', :instrument, :band, :album, :genre
    fetches 'music', :mambo_no_5 # rubocop:disable Naming/VariableNumber

    class << self
      def key = sample(keys) + sample(key_variants)

      def chord = key + sample(chord_types)

      def keys = NOTE_LETTERS

      def key_variants = ACCIDENTAL_SIGNS

      def key_types = KEY_TYPES

      def chord_types = CHORD_TYPES
    end

    class BossaNova < Base
      fetches_plural 'bossa_nova', :artist, :song
    end

    class GratefulDead < Base
      fetches_plural 'grateful_dead', :player, :song
    end

    class Hiphop < Base
      fetches 'music.hiphop', :artist, :groups, :subgenres
    end

    class Opera < Base
      fetches 'opera.german', mozart_german: 'by_wolfgang_amadeus_mozart', beethoven: 'by_ludwig_van_beethoven',
                              weber: 'by_carl_maria_von_weber', strauss: 'by_richard_strauss',
                              wagner: 'by_richard_wagner',
                              schumann: 'by_robert_schumann', schubert: 'by_franz_schubert', berg: 'by_alban_berg'
      fetches 'opera.italian', verdi: 'by_giuseppe_verdi', rossini: 'by_gioacchino_rossini',
                               donizetti: 'by_gaetano_donizetti', bellini: 'by_vincenzo_bellini',
                               mozart_italian: 'by_wolfgang_amadeus_mozart',
                               gluck_italian: 'by_christoph_willibald_gluck'
      fetches 'opera.french', gluck_french: 'by_christoph_willibald_gluck', ravel: 'by_maurice_ravel',
                              berlioz: 'by_hector_berlioz', bizet: 'by_georges_bizet', gounod: 'by_charles_gounod',
                              saint_saens: 'by_camille_saint_saens'

      class << self
        # Two works in one string, without a separator: upstream's output.
        def mozart = mozart_italian + mozart_german

        def gluck = gluck_italian + gluck_french
      end
    end

    class PearlJam < Base
      fetches_plural 'pearl_jam', :musician, :album, :song
    end

    class Phish < Base
      fetches_plural 'phish', :album, :musician, :song
    end

    class Prince < Base
      fetches 'prince', :song, :lyric, :album, :band
    end

    class RockBand < Base
      fetches 'rock_band', :name, :song
    end

    class Rush < Base
      fetches_plural 'rush', :player, :album
    end

    class SmashingPumpkins < Base
      fetches_plural 'smashing_pumpkins', :musician, :album, :song
      fetches 'smashing_pumpkins', :lyric
    end

    class UmphreysMcgee < Base
      fetches 'umphreys_mcgee', :song
    end
  end
end
