import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/stream_match.dart';

void main() {
  group('StreamMatch.hasJunkKeyword', () {
    test('detects sample, trailer, teaser, promo, extras, NCOP/NCED', () {
      expect(StreamMatch.hasJunkKeyword('Dune.2021.1080p.SAMPLE.mkv'), isTrue);
      expect(StreamMatch.hasJunkKeyword('Avengers Doomsday - Official Trailer.mp4'), isTrue);
      expect(StreamMatch.hasJunkKeyword('Show.S01E01.NCOP1.mkv'), isTrue);
      expect(StreamMatch.hasJunkKeyword('Disclosure.Day.2026.1080p.WEB-DL.mkv'), isFalse);
    });
  });

  group('StreamMatch.extractYear', () {
    test('extracts release year and ignores resolutions/codecs', () {
      expect(StreamMatch.extractYear('Dune.2021.2160p.WEB-DL.x265.mkv'), 2021);
      expect(StreamMatch.extractYear('Old.Movie.1984.1080p.BluRay.mkv'), 1984);
      expect(StreamMatch.extractYear('No.Year.1080p.x264.mp4'), isNull);
    });
  });

  group('StreamMatch.parseEpisodeMarker', () {
    test('parses SxxEyy, 1x02, Episode N, and season packs', () {
      final a = StreamMatch.parseEpisodeMarker('Breaking.Bad.S02E09.1080p.mkv');
      expect(a.season, 2);
      expect(a.episode, 9);
      expect(a.isEpisodic, isTrue);

      final b = StreamMatch.parseEpisodeMarker('Show 1x04 720p.mp4');
      expect(b.season, 1);
      expect(b.episode, 4);

      final c = StreamMatch.parseEpisodeMarker('Anime Episode 1120 Sub');
      expect(c.season, isNull);
      expect(c.episode, 1120);

      final d = StreamMatch.parseEpisodeMarker('Breaking.Bad.S02.COMPLETE.1080p');
      expect(d.isSeasonPack, isTrue);
      expect(d.isEpisodic, isTrue);
    });
  });

  group('StreamMatch.evaluateCandidate', () {
    test('rejects remake year mismatch for text search, allows ±1 year', () {
      final remake = StreamMatch.evaluateCandidate(
        candidateText: 'Dune 1984 1080p BluRay.mkv',
        wantedTitles: const ['Dune'],
        isMovie: true,
        wantedYear: 2021,
      );
      expect(remake.rejected, isTrue);

      final festival = StreamMatch.evaluateCandidate(
        candidateText: 'Dune 2020 1080p WEB-DL.mkv',
        wantedTitles: const ['Dune'],
        isMovie: true,
        wantedYear: 2021,
      );
      expect(festival.rejected, isFalse);
    });

    test('rejects episodic file for movie and wrong episode for TV', () {
      final wrongType = StreamMatch.evaluateCandidate(
        candidateText: 'Harry.Potter.S01E01.1080p.mkv',
        wantedTitles: const ['Harry Potter'],
        isMovie: true,
      );
      expect(wrongType.rejected, isTrue);

      final wrongEp = StreamMatch.evaluateCandidate(
        candidateText: 'Harry.Potter.S01E03.1080p.mkv',
        wantedTitles: const ['Harry Potter'],
        isMovie: false,
        wantedSeason: 1,
        wantedEpisode: 1,
      );
      expect(wrongEp.rejected, isTrue);

      final rightEp = StreamMatch.evaluateCandidate(
        candidateText: 'Harry.Potter.S01E01.1080p.mkv',
        wantedTitles: const ['Harry Potter'],
        isMovie: false,
        wantedSeason: 1,
        wantedEpisode: 1,
      );
      expect(rightEp.rejected, isFalse);
      expect(rightEp.scoreDelta, greaterThan(0));
    });

    test('rejects trailers even for trusted ID sources', () {
      final t = StreamMatch.evaluateCandidate(
        candidateText: 'Dune 2021 Official Trailer 4K',
        wantedTitles: const ['Dune'],
        isMovie: true,
        wantedYear: 2021,
        trustedIdMatch: true,
      );
      expect(t.rejected, isTrue);
    });
  });

  group('StreamMatch.isDurationPlausible', () {
    test('checks movie and episode runtime ratios', () {
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 2), expectedMinutes: 140, isMovie: true), isFalse);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 142), expectedMinutes: 140, isMovie: true), isTrue);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 240), expectedMinutes: 140, isMovie: true), isFalse);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 2), expectedMinutes: 45, isMovie: false), isFalse);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 42), expectedMinutes: 45, isMovie: false), isTrue);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 2), expectedMinutes: null, isMovie: true), isTrue);
      expect(StreamMatch.isDurationPlausible(const Duration(minutes: 2), expectedMinutes: 140, isMovie: true, isShortOrLive: true), isTrue);
    });
  });

  group('StreamMatch.consensusOutliers', () {
    test('flags outlier duration when 2+ sources agree', () {
      final outliers = StreamMatch.consensusOutliers([8700, 8760, 8680, 5400]);
      expect(outliers, {3});
      expect(StreamMatch.consensusOutliers([8700, 5400]), isEmpty);
    });
  });
}
