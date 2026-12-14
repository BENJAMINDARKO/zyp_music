/// Playlists that editors at YouTube Music, Apple Music and Deezer keep up to
/// date, by mood and by genre.
library;

/// One playlist, or several that only make sense together.
///
/// An id is one of:
/// - a YouTube Music playlist (`RDCLAK…`),
/// - an Apple Music playlist (`pl.…`),
/// - a Deezer playlist (`dz:…`),
/// - `search:x,y:a|b`, for what no service has a playlist of: the songs
///   that listeners' playlists agree on, found by searching for a and b and
///   with x or y in their name. All of these are for African music, so only
///   African artists count.
class SongList {
  const SongList(this.ids, {this.family, this.gospelOnly = false});

  final List<String> ids;

  /// The genre family it is from, so that listeners get their own genres
  /// first. Null when it suits everyone.
  final String? family;

  /// Whether to leave out artists known for other music. Listeners add a few
  /// of those to their worship playlists.
  final bool gospelOnly;
}

/// A moment rather than a genre.
class Mood {
  const Mood(this.id, this.label, this.lists);

  final String id;
  final String label;
  final List<SongList> lists;
}

const africanFamilies = {'highlife', 'afrobeats', 'amapiano', 'bongo', 'rumba'};
const africanCountries = {
  'GH', 'NG', 'ZA', 'KE', 'TZ', 'UG', 'CM', 'CI', 'SN', 'CD', 'CG', 'RW',
  'ZM', 'ZW', 'BW', 'NA', 'MW', 'MZ', 'AO', 'GA', 'BJ', 'TG', 'BF', 'ML',
  'NE', 'GN', 'GM', 'SL', 'LR', 'ET', 'BI', 'SS', 'SZ', 'LS',
};

const moods = <Mood>[
  Mood('mood-party', 'Party', [
    // Afrobeats Party
    SongList(['RDCLAK5uy_nEnpCM6rHJYEPKumrMpR8HJaRCww_vr5U'], family: 'afrobeats'),
    // Deezer: Afro Party
    SongList(['dz:1970037542'], family: 'afrobeats'),
    // Owambe
    SongList(['RDCLAK5uy_kusKyP_f1P5bJdB7OvlUFBvbFM7yR5efY'], family: 'afrobeats'),
    // AmaPiano Trip
    SongList(['RDCLAK5uy_mSn-M-lIm2IdR8jiJpnYnbwO8BUCTAjX0'], family: 'amapiano'),
    // Afro-Piano Gbedu
    SongList(['RDCLAK5uy_nqUUZaGFNYIcBMiuXqzv4YbRUnpvK5KWY'], family: 'afrobeats'),
    // Bashment Party
    SongList(['RDCLAK5uy_nLUMOygwJOsoDb_WlEj8EyihlVJ0d-XNw'], family: 'dancehall'),
    // Ultimate Hip-Hop Party
    SongList(['RDCLAK5uy_mdFeaJL-S0sClXygtjtCC1WlP1F0-qRRk'], family: 'hip-hop'),
    // Deezer: Hip-Hop Party Anthems
    SongList(['dz:10335983602'], family: 'hip-hop'),
    // Dance Party Hits
    SongList(['RDCLAK5uy_mkXiaMATud8GJQ3aX7f0nCeCqvehA9wTQ'], family: 'house'),
    // Shout-Out Party Hits
    SongList(['RDCLAK5uy_n4PuqfjXs63tz7E3lEs2av_rSBmuJqf-k'], family: 'pop'),
    // Deezer: Pop Party
    SongList(['dz:1386208615'], family: 'pop'),
    // Pura Sabrosura
    SongList(['RDCLAK5uy_kQ2uag3ZJCpVPbrJdjPYi06aUgr-n1eX0'], family: 'latin'),
    // R&B Party
    SongList(['RDCLAK5uy_kwJTdGJj4KpaItCZogif_xkH69VyeERKw'], family: 'rnb'),
    // Apple: ghana-bounce
    SongList(['pl.06f0575bf9514f399e1bce8c7a8d733d'], family: 'highlife'),
  ]),
  Mood('mood-feelgood', 'Feel good', [
    // Afropoppin'
    SongList(['RDCLAK5uy_kgq15xjENxUuOZNY3PFZhM_FcQjvwZn28'], family: 'afrobeats'),
    // Deezer: Feel Good Afro
    SongList(['dz:10567515462'], family: 'afrobeats'),
    // Apple: sing-afrobeats
    SongList(['pl.89a5e71413ed4605ae70565f122cf847'], family: 'afrobeats'),
    // Happy Pop Hits
    SongList(['RDCLAK5uy_mfdqvCAl8wodlx2P2_Ai2gNkiRDAufkkI'], family: 'pop'),
    // Deezer: Feel Good Pop
    SongList(['dz:1964085082'], family: 'pop'),
    // Feel-Good R&B Vibes
    SongList(['RDCLAK5uy_kF-D-D23zHZ5JcC1mO5EhQEPqZ9-SK4NU'], family: 'rnb'),
    // Feel-Good Hip Hop and R&B
    SongList(['RDCLAK5uy_mkEwQuegHYB8_aAzBO8Q__6gGoaFblISw'], family: 'hip-hop'),
    // Classic Sunshine Soul
    SongList(['RDCLAK5uy_l2TM_OtxemStsZKi_LTP5F3RhYH8FGZDU'], family: 'soul'),
    // Feel-Good Classic Rock
    SongList(['RDCLAK5uy_lWy02cQBnTVTlwuRauaGKeUDH3L6PXNxI'], family: 'rock'),
    // Apple: feeling-good
    SongList(['pl.10fc76a3edc14e759deb60535854e339']),
  ]),
  Mood('mood-chill', 'Chill', [
    // Apple: chill-afrobeats, Apple: chill-africa
    SongList([
      'pl.5a12841e4f7c4504b35534e8777fe6af',
      'pl.61082c7225364322924af87644750c19',
    ], family: 'afrobeats'),
    // Deezer: Afro Chill
    SongList(['dz:7437750224'], family: 'afrobeats'),
    // Apple: afro-soul-mix
    SongList(['pl.8cc11ab005fe4136b54d93be258be9f6'], family: 'afrobeats'),
    // Chill R&B
    SongList(['RDCLAK5uy_mX4JK0m7lhZ8Egv1E7bbXox_e0k6rGejo'], family: 'rnb'),
    // Deezer: Chill R&B
    SongList(['dz:3196481502'], family: 'rnb'),
    // Chilled Hip-Hop
    SongList(['RDCLAK5uy_myzznSrnHv4d3VAWYEFRkjuSvgiAXZshk'], family: 'hip-hop'),
    // Apple: chill-yanos
    SongList(['pl.a07214cf4c7b49148b53b42f5f41adce'], family: 'amapiano'),
    // Unwind
    SongList(['RDCLAK5uy_np_soSTj6w3-N7Dh_xmdDpQINJ8LsVpa8'], family: 'pop'),
    // Apple: caribbean-chill
    SongList(['pl.878301baf2e74044ae1861cd25614379'], family: 'reggae'),
    // Mellow Indie
    SongList(['RDCLAK5uy_l98GhjIKA5yKA4lCEq4uAyMpAvJtupQ0k'], family: 'indie'),
    // Soothing Soul
    SongList(['RDCLAK5uy_k0oJ5JQqsSSQQvYS8xzcAh29CFryqs0mc'], family: 'soul'),
    // deep chill
    SongList(['RDCLAK5uy_mPolD_J22gS1SKxufARWcTZd1UrAH_0ZI'], family: 'house'),
  ]),
  Mood('mood-romance', 'Romance', [
    // Apple: davido-love-songs, Apple: burna-boy-love-songs, Apple: wizkid-love-songs, Apple: ayra-starr-love-songs, Apple: rema-love-songs, Apple: tiwa-savage-love-songs, Apple: adekunle-gold-love-songs
    SongList([
      'pl.91b0fdbe44ba433aa9c498ab3d745bde',
      'pl.54f8c9595a7c414993e03207ced6fa5a',
      'pl.fecaf01312c341e48b7ca4ea362ad299',
      'pl.b5c3588db3214673bd85cbe058cc4f85',
      'pl.49fe58c6e86a40b38e0820f610f0fdc5',
      'pl.7a74f8f39bb646828a54d4640718af20',
      'pl.bfbe6c20fd044de7aee31f2e651abb4c',
    ], family: 'afrobeats'),
    // Deezer: Afro Love
    SongList(['dz:11093412482'], family: 'afrobeats'),
    // listeners' playlists
    SongList(['search:love:ghana love songs|ghanaian love songs|highlife love songs'], family: 'highlife'),
    // listeners' playlists
    SongList(['search:love:afrobeats love songs|nigerian love songs'], family: 'afrobeats'),
    // Cuffin' Season
    SongList(['RDCLAK5uy_kfYirvQ6KXjHJBgPBl5kAqoWrg4VMMkiY'], family: 'rnb'),
    // Never-Ending Slow Jams
    SongList(['RDCLAK5uy_m5EyAGTathBjwdrXC6D2G9AR-YmJrAkpw'], family: 'rnb'),
    // Ultimate Love Songs
    SongList(['RDCLAK5uy_kW-moSFMAFOKAIVYn9IDrZKWEJA3cP9UU'], family: 'pop'),
    // Deezer: Love Ballads
    SongList(['dz:1311397405'], family: 'pop'),
    // Seductive Soul
    SongList(['RDCLAK5uy_lYxGCvlH6aQvbrVefXvZ59Xs9kSLzKnds'], family: 'soul'),
    // Hip Hop Romance
    SongList(['RDCLAK5uy_lm18Vbo6c2oDZR4CiiuaENtS5LEJQ6YNs'], family: 'hip-hop'),
    // Reggae for Lovers
    SongList(['RDCLAK5uy_kr2cSFpj4mFgorpgYn66fsxXRXHGsv5fk'], family: 'reggae'),
    // Romantic Salsa
    SongList(['RDCLAK5uy_luXvMOlkHOGutL8Pvnffb40qopTvgaC6k'], family: 'latin'),
    // Country Love Songs
    SongList(['RDCLAK5uy_nQxlZPgHIHqeehQYGFbmuFe4jGUuUJwoc'], family: 'country'),
    // Zouk Love
    SongList(['RDCLAK5uy_mwPENoJkIZpAZvKBEUH-Sqxb5bvc-7QRw'], family: 'rumba'),
  ]),
  // Worldwide songs for everyone, with no lists for one part of the world.
  Mood('mood-heartbreak', 'Heartbreak', [
    // Heartbreak R&B
    SongList(['RDCLAK5uy_mlCuXCLbZRaFtSbgEj7ItgqMbfoZ7La8Q'], family: 'rnb'),
    // Burn the Photos
    SongList(['RDCLAK5uy_nRFKmL13urbE-A89oJfnt1-u1hfiCLriA'], family: 'pop'),
    // Deezer: Sad Pop
    SongList(['dz:8616373542'], family: 'pop'),
    // Hip Hop Heartbreak
    SongList(['RDCLAK5uy_lCC0VtpY8hH9OFEFzaPBfwTsV6bK0f0yU'], family: 'hip-hop'),
    // End of the Road: Classic R&B Breakup
    SongList(['RDCLAK5uy_k_rqLx4HcwIPeuLQHuda_ZahMCB6_Rt2A'], family: 'soul'),
    // Apple: heartbreak-pop
    SongList(['pl.91f43a875d694022ba4b338fce6a8c48'], family: 'pop'),
    // Country Breakup
    SongList(['RDCLAK5uy_nV9MJn7pf449MdQWIk2lQlPdi0emqvyK8'], family: 'country'),
    // sad summer
    SongList(['RDCLAK5uy_nuMpvdFFPBATWGBB1IQEokh8u3jELKnSc'], family: 'indie'),
  ]),
  Mood('mood-praise', 'Praise', [
    // Afro Gospel Hotlist
    SongList(['RDCLAK5uy_nt_rV4HSIclVcjSe9sOdwr279gx-seLQs'], family: 'afrobeats'),
    // Apple: african-gospel
    SongList(['pl.c5b1ec8662674e41a3e16044190e9dfa'], family: 'afrobeats'),
    // Apple: afrobeats-gospel
    SongList(['pl.4d18aab616b742a2aa659f2445b6c94a'], family: 'afrobeats'),
    // listeners' playlists
    SongList(['search:praise,gospel:ghana praise songs|ghana gospel'],
        family: 'highlife', gospelOnly: true),
    // Gospel Rave-Ups
    SongList(['RDCLAK5uy_l7Bl3_ffQhInMkrstnbspB6Rp8SOecl64'], family: 'gospel'),
    // Gospel Hotlist
    SongList(['RDCLAK5uy_mDPKEtyP4IUKNDoObth3IgjxJMYUXfyHg'], family: 'gospel'),
    // Naija Gospel Hits 2026
    SongList(['RDCLAK5uy_lQvr5vPVRqdeLsIhXxeXaxYwVS9mYNsUU'], family: 'gospel'),
    // Timeless Gospel Hits
    SongList(['RDCLAK5uy_kZFOUXnpa_oJMql3vYc-jq6yVxwqhdkrM'], family: 'soul'),
    // Christian-Pop Party
    SongList(['RDCLAK5uy_l-m4KuaFBarJN_uOuzMHHS1t8scaDFyW0'], family: 'pop'),
  ]),
  Mood('mood-spirit', 'In the Spirit', [
    // Naija Worship
    SongList(['RDCLAK5uy_kkz5xtDWVOAYIbx5v9c4rnuh7LNcniX2A'], family: 'afrobeats'),
    // listeners' playlists
    SongList(['search:worship:ghana worship songs|ghana gospel worship'],
        family: 'highlife', gospelOnly: true),
    // Praise & Worship Hotlist
    SongList(['RDCLAK5uy_lCX6fpOJOSmYQ9L-JdAddVgbTzipcnLsI'], family: 'gospel'),
    // Apple: gospel-worship
    SongList(['pl.2bdba44288924df98a9118c263a1b5a8'], family: 'gospel'),
    // Christian Worship
    SongList(['RDCLAK5uy_nTDIdrAE7OVgc3Y3PjnGdGBJFClq7bBu0'], family: 'gospel'),
    // Peaceful Christian
    SongList(['RDCLAK5uy_mGywdw0Joks_X2LMz6g0Bb6NN9QgDUEV8'], family: 'pop'),
  ]),
  Mood('mood-workout', 'Workout', [
    // Afrobeats Workout
    SongList(['RDCLAK5uy_nzmeshclfyjDbrCByeUO-eUMHkJXhng24'], family: 'afrobeats'),
    // Deezer: Afrobeats Workout
    SongList(['dz:6091186264'], family: 'afrobeats'),
    // Apple: afrobeats-workout
    SongList(['pl.9a34a64942bb4df7a22f1e8d4327c755'], family: 'afrobeats'),
    // Beast Mode Hip-Hop
    SongList(['RDCLAK5uy_k1VVBVsS6pu1pVkYZK2B0EWic3i4j_TY4'], family: 'hip-hop'),
    // Deezer: Rap Workout
    SongList(['dz:1719648481'], family: 'hip-hop'),
    // Afro Easy Workout
    SongList(['RDCLAK5uy_kkwnm5qZgsZsJwXntzHSgFuW5FjcSS0EU'], family: 'amapiano'),
    // Pump-Up Pop
    SongList(['RDCLAK5uy_mVJ3RRi_YBfUJnZnQxLAedQQcXHujbUcg'], family: 'pop'),
    // Deezer: Pop Workout
    SongList(['dz:2532117644'], family: 'pop'),
    // HIIT Workout
    SongList(['RDCLAK5uy_mcd5hbKGTuwPRREfC4-0foufnfjx90hrg'], family: 'house'),
    // Classic Rock Workout
    SongList(['RDCLAK5uy_kovrJvAQzuQCku4kU98wkoOydwQTGjdPY'], family: 'rock'),
    // Heavy Metal Workout
    SongList(['RDCLAK5uy_lFuA--WIEukXUJ93HkgnVOv0Bs02c_O4g'], family: 'metal'),
    // Apple: r-b-workout
    SongList(['pl.34e31ce1c28249c39478a4416bfd6a3a'], family: 'rnb'),
    // Apple: dancehall-workout
    SongList(['pl.d49356ef1d4542128f01e41bbf82069c'], family: 'dancehall'),
    // Apple: hip-hop-workout
    SongList(['pl.4c62f568a0d64293a9c362037175c09b'], family: 'drill'),
  ]),
  Mood('mood-throwback', 'Throwback', [
    // Naija 2000s Hits
    SongList(['RDCLAK5uy_l_fODSZ3_6b4ft1zbA2a_1iDxVTfQmz_Q'], family: 'afrobeats'),
    // Naija 2010s Hits
    SongList(['RDCLAK5uy_mfuAOVrpzolzVSNCU6ekcPE_JrslkppBg'], family: 'afrobeats'),
    // Apple: hiplife-essentials
    SongList(['pl.e6be89aa82654e4ca0a0d487488a49be'], family: 'highlife'),
    // Apple: golden-oldies-the-highlife
    SongList(['pl.6b64f4a24f8341289da7e855c11fa322'], family: 'highlife'),
    // '90s R&B
    SongList(['RDCLAK5uy_lQi-t2mN-swhdhGPOg4h4Zw-P5KzdwUSM'], family: 'rnb'),
    // '00s Hip Hop
    SongList(['RDCLAK5uy_n4g8XbXdlPTtik7Fwl4RU3Gij-63HBsmo'], family: 'hip-hop'),
    // The Hits: '00s
    SongList(['RDCLAK5uy_l2pHac-aawJYLcesgTf67gaKU-B9ekk1o'], family: 'pop'),
    // '90s Rock
    SongList(['RDCLAK5uy_l6aLGm9YTfnptXPJCncaK3NpN_0bX3I0w'], family: 'rock'),
    // '80s R&B + Soul
    SongList(['RDCLAK5uy_lkc6zoUgat_9ifg8CCcqE_9I4cc8nNZv8'], family: 'soul'),
    // '00s Dance
    SongList(['RDCLAK5uy_kdvxMsHE0RUWzsMvo_HxpFf4eYX0WdhxU'], family: 'house'),
    // Classic Latin Hits
    SongList(['RDCLAK5uy_m-H5tH6XKlmMxXlwyUSgwCdGC1dCpaQsk'], family: 'latin'),
  ]),
  Mood('mood-latenight', 'Late night', [
    // Late-Night Rendezvous
    SongList(['RDCLAK5uy_mJ-H_Q5lqmCSaafE1bcTludk3mdAlxw10'], family: 'rnb'),
    // The Quiet Storm
    SongList(['RDCLAK5uy_kEr0flXHYLeFC8vz4_7E5rwLxvu1AhH9Q'], family: 'rnb'),
    // Night Drive
    SongList(['RDCLAK5uy_l3Bakjk6LXgoaoUDbuL9RRZU408Iq0ikA'], family: 'pop'),
    // Apple: afro-soul-mix
    SongList(['pl.8cc11ab005fe4136b54d93be258be9f6'], family: 'afrobeats'),
    // Apple: late-night-tip
    SongList(['pl.4612cefa5fe343a9840fff8f8dd0c2f7'], family: 'hip-hop'),
    // Apple: private-school-piano
    SongList(['pl.9e0d8bdae7284dbd9791f2f402e461de'], family: 'amapiano'),
    // Late Night Blues
    SongList(['RDCLAK5uy_kyynJJB9cOtVL1q2qcMR3te9qBWuHuEcs'], family: 'jazz'),
    // Apple: late-night-drive
    SongList(['pl.ce61f0565d654619959f82b402b78155'], family: 'house'),
  ]),
  Mood('mood-roadtrip', 'Road trip', [
    // Afrobeats Now
    SongList(['RDCLAK5uy_kmq8ZD0NbHbKkZZ6frtlEjd8khfeZrAd0'], family: 'afrobeats'),
    // Deezer: roadtrip radio
    SongList(['dz:2251726662'], family: 'pop'),
    // Rock on the Road
    SongList(['RDCLAK5uy_mbAnKcLof04zqrTZhycIa1i-bZaG0YdOE'], family: 'rock'),
    // Ultimate Pop-Rock Road Trip
    SongList(['RDCLAK5uy_k7ceS3D1oUtYgw66zIF2sPV8rU29_7ZY8'], family: 'pop'),
    // Vibes on Deck
    SongList(['RDCLAK5uy_m_hXTIKF2MjTVBpLZMeSRk6Wr81x2BhJQ'], family: 'hip-hop'),
    // Country Road Trip
    SongList(['RDCLAK5uy_l84KcMUeG4CFjt1GKaiURJpD3e8LuGfJg'], family: 'country'),
    // Latin Road Trip
    SongList(['RDCLAK5uy_lfrhcsA9mi5r8rMaOxUXZigyRfM9Gc-jU'], family: 'latin'),
    // Windows-Down EDM
    SongList(['RDCLAK5uy_npkiQvDU863KxBgX_eaYo-LCIuM3qZtqo'], family: 'house'),
    // Apple: ghana-groove-troski-vibe
    SongList(['pl.db77aa54bf8647968e24592c36810d72'], family: 'highlife'),
  ]),
  Mood('mood-focus', 'Focus', [
    // Lofi Loft
    SongList(['RDCLAK5uy_kb7EBi6y3GrtJri4_ZH56Ms786DFEimbM']),
    // Deezer: Focus
    SongList(['dz:8749343942']),
    // Lofi Flow State
    SongList(['RDCLAK5uy_nZJzoZEBYRptA2XXskbxGTvKkevapT_F4']),
    // Classical Focus
    SongList(['RDCLAK5uy_n9hGvSNdO2TpX8jJuiThvnfrfIi1qNRnY'], family: 'classical'),
    // Jazz Focus
    SongList(['RDCLAK5uy_n7hJdfgnhIUKMgZ8afb77pS4ZF1zCAI7c'], family: 'jazz'),
    // Electronic Mind Focus
    SongList(['RDCLAK5uy_nIQ-vZjrOsAAHK2SNZZO7mJ0e1yak6baE'], family: 'house'),
  ]),
  Mood('mood-sleep', 'Sleep', [
    // sleep
    SongList(['RDCLAK5uy_naZbZR0biQkhIHsrfLLQ8bn2qNIzFy05s']),
    // Deezer: Sleep
    SongList(['dz:733113466']),
    // Soothing Classical Harp
    SongList(['RDCLAK5uy_n7sTcaLpQClN41GSmP1jFn2pZs2uPeSw4'], family: 'classical'),
    // Deep Sleep Meditation
    SongList(['RDCLAK5uy_l2OjbOL4oVkkHE86UT6oQCNufuv8d0luQ']),
    // Apple: sleep
    SongList(['pl.a7390879c8a3470594860aa452f2ae24']),
    // Apple: piano-sleep
    SongList(['pl.0c99e70862bb4d07bd7eeaba01760a92']),
  ]),
];

/// By the id of a genre family.
const genreLists = <String, List<SongList>>{
  'afrobeats': [
    // Afrobeats Now
    SongList(['RDCLAK5uy_kmq8ZD0NbHbKkZZ6frtlEjd8khfeZrAd0']),
    // Apple: afrobeats-hits
    SongList(['pl.dc349df19c6f410d874c197db63ecfed']),
    // Deezer: Afrobeats Hits
    SongList(['dz:3153080842']),
    // Top Afropop
    SongList(['RDCLAK5uy_nKKDoXkBvkqq7jfjQSUUCUeDk5tWTgqIw']),
    // Apple: ghana-bounce
    SongList(['pl.06f0575bf9514f399e1bce8c7a8d733d']),
    // Deezer: Afro Hits
    SongList(['dz:1440614715']),
    // Naija Central
    SongList(['RDCLAK5uy_neIs9hOph3zqvYdh95XsUdNSFK7YPDbaA']),
    // Apple: africa-now
    SongList(['pl.a0794db8bc6f45888834fa708a674987']),
    // Deezer: New Afro
    SongList(['dz:1257036831']),
    // Apple: new-in-afrobeats
    SongList(['pl.540e1ff15b544e93bb012e477bce22d1']),
  ],
  'highlife': [
    // Apple: highlife
    SongList(['pl.bca938dde75241bfaeaf8f2d6efc0695']),
    // Apple: highlife-essentials
    SongList(['pl.21f696d06ac641238610bb4b9ee25f0d']),
    // Apple: hiplife-essentials
    SongList(['pl.e6be89aa82654e4ca0a0d487488a49be']),
    // Apple: golden-oldies-the-highlife
    SongList(['pl.6b64f4a24f8341289da7e855c11fa322']),
  ],
  'amapiano': [
    // Amapiano Essence
    SongList(['RDCLAK5uy_kFK3qOw4V1NF5mj3eBKCpEky_8469RkhE']),
    // Apple: amapiano-lifestyle
    SongList(['pl.c636d9c5362c49da8e3eb3834ebb0924']),
    // Deezer: Amapiano Finest
    SongList(['dz:5964916564']),
    // AmaPiano Trip
    SongList(['RDCLAK5uy_mSn-M-lIm2IdR8jiJpnYnbwO8BUCTAjX0']),
    // Apple: new-in-amapiano
    SongList(['pl.c05b10623a984376a1528fe240f710a8']),
    // Apple: viral-amapiano
    SongList(['pl.40767611774f4d75a340e7627f3849b6']),
  ],
  'hip-hop': [
    // On Everything: Today's Hip-Hop Hits
    SongList(['RDCLAK5uy_lBGRuQnsG37Akr1CY4SxL0VWFbPrbO4gs']),
    // Apple: rap-life
    SongList(['pl.abe8ba42278f4ef490e3a9fc5ec8e8c5']),
    // Deezer: Rap Bangers
    SongList(['dz:1996494362']),
    // All-Time Hip Hop Hits
    SongList(['RDCLAK5uy_kw2wIlEv9llILhO0qoMTLsBBhmjzuibAc']),
    // Apple: hip-hop-hits
    SongList(['pl.87c7af5767764860a0e3368d0bef9a6f']),
    // Deezer: Fresh Rap
    SongList(['dz:6682665064']),
  ],
  'drill': [
    // The Roads: Drill & Street Rap
    SongList(['RDCLAK5uy_k5hnUgn7gTVO6aiZQF2qcSlxzNB-iF5rk']),
    // Apple: uk-rap-list
    SongList(['pl.34f49da94e154549b21d11284bc72187']),
    // Deezer: Drill Scenes
    SongList(['dz:10581717182']),
    // listeners' playlists
    SongList(['search:drill,asakaa:asakaa ghana drill|ghana drill']),
    // Motive: UK Rap
    SongList(['RDCLAK5uy_miUZvgsFyAog8xtjdFBCnM3EGJcG5ZRUk']),
    // Deezer: UK Rap
    SongList(['dz:10361171462']),
  ],
  'rnb': [
    // Highline: Today's R&B Hits
    SongList(['RDCLAK5uy_mu-BhJj3yO1OXEMzahs_aJVtNWJwAwFEE']),
    // Apple: r-b-now
    SongList(['pl.b7ae3e0a28e84c5c96c4284b6a6c70af']),
    // Deezer: R&B Hits
    SongList(['dz:1999466402']),
    // Biggest R&B Hits
    SongList(['RDCLAK5uy_kEtrQFmd2q44rtlNH5ukTHmda2jzWkwO0']),
    // Apple: r-b-hits
    SongList(['pl.ffa2178ab08f4080bcf4075e14a1c3fe']),
    // Deezer: R&B New Gen
    SongList(['dz:1786922822']),
  ],
  'pop': [
    // Pop Hotlist
    SongList(['RDCLAK5uy_npj3EI5VV_uv_GdeeNgVpsGe5n_9YwzoI']),
    // Apple: a-list-pop
    SongList(['pl.5ee8333dbe944d9f9151e97d92d1ead9']),
    // Deezer: Feel Good Pop
    SongList(['dz:1964085082']),
    // Pop Certified
    SongList(['RDCLAK5uy_lBNUteBRencHzKelu5iDHwLF6mYqjL-JU']),
    // Deezer: Pop Party
    SongList(['dz:1386208615']),
    // Pop's Biggest Hits
    SongList(['RDCLAK5uy_nmS3YoxSwVVQk9lEQJ0UX4ZCjXsW_psU8']),
  ],
  'gospel': [
    // Afro Gospel Hotlist
    SongList(['RDCLAK5uy_nt_rV4HSIclVcjSe9sOdwr279gx-seLQs']),
    // Apple: african-gospel
    SongList(['pl.c5b1ec8662674e41a3e16044190e9dfa']),
    // Gospel Hotlist
    SongList(['RDCLAK5uy_mDPKEtyP4IUKNDoObth3IgjxJMYUXfyHg']),
    // Apple: nigerian-gospel-essentials
    SongList(['pl.61c98b6339da4feabbcc80b7bb42fb65']),
    // Naija Worship
    SongList(['RDCLAK5uy_kkz5xtDWVOAYIbx5v9c4rnuh7LNcniX2A']),
    // Apple: gospel-worship
    SongList(['pl.2bdba44288924df98a9118c263a1b5a8']),
    // Praise & Worship Hotlist
    SongList(['RDCLAK5uy_lCX6fpOJOSmYQ9L-JdAddVgbTzipcnLsI']),
  ],
  'dancehall': [
    // Dancehall Massive
    SongList(['RDCLAK5uy_kLlZd5Jbj9l8sY6TP5Q7Qd2FrFs6sAqcg']),
    // Apple: dancehall-bangers
    SongList(['pl.56ff4797074a4d8a91119de53d381705']),
    // Deezer: Dancehall Classics
    SongList(['dz:2448916642']),
    // Dancehall Essentials
    SongList(['RDCLAK5uy_kKSL58K7ReSqMM5jwKWS7-kAgEBWLU5CI']),
    // Apple: run-tings
    SongList(['pl.e75fb4f0f6f649a89f7c28ef4cc0442f']),
    // Deezer: Dancehall Club
    SongList(['dz:2046959324']),
  ],
  'reggae': [
    // Reggae Central
    SongList(['RDCLAK5uy_mZDoH2_5bVDeBMfMPsO_gFHLUfJiem8-Y']),
    // Apple: all-reggae
    SongList(['pl.70e5370006504b09bff1119a281119f0']),
    // Deezer: Reggae Essentials
    SongList(['dz:2448918882']),
    // Essential Reggae
    SongList(['RDCLAK5uy_lheErTnEXzx41DFOdllzXH0qFOH6I6rbo']),
    // Deezer: New Reggae
    SongList(['dz:2042023484']),
  ],
  'soul': [
    // Funk & Soul Power
    SongList(['RDCLAK5uy_kOJNgwq4_Es1d2f9Z95etYKgzaQ6l5xd8']),
    // Deezer: Neo Soul Hits
    SongList(['dz:1840772682']),
    // Neo-Soul Revival
    SongList(['RDCLAK5uy_l8gRf-W7IZq0qHUkIiTiMvztkfkR-Q1lU']),
    // Deezer: Soul Essentials
    SongList(['dz:1257789321']),
    // Sing-Along Soul
    SongList(['RDCLAK5uy_nGDY-5g7jyCekbxTiefop3LlmXZ4pUPlo']),
  ],
  'house': [
    // Chroma: Today's Dance Hits
    SongList(['RDCLAK5uy_kLWIr9gv1XLlPbaDS965-Db4TrBoUTxQ8']),
    // Apple: dancexl
    SongList(['pl.6bf4415b83ce4f3789614ac4c3675740']),
    // Deezer: Global Dance Hits
    SongList(['dz:706093725']),
    // House + Techno Hotlist
    SongList(['RDCLAK5uy_n64_P7t3MmbTu7jziSk48DL-oRWO98CPE']),
    // Deezer: Selected House
    SongList(['dz:1950581322']),
    // Afro-House Sensations
    SongList(['RDCLAK5uy_nc1rJer0ujwb18gK4ainV9G7CjnBgn_G4']),
    // EDM Anthems
    SongList(['RDCLAK5uy_k8M88-3MJRUSCbipYWLH5socYNhDI06Sc']),
  ],
  'rock': [
    // Maximum Decibels: Today's Rock Hits
    SongList(['RDCLAK5uy_k5vcGRXixxemtzK1eKDS7BeHys7mvYOdk']),
    // Apple: classic-rock-essentials
    SongList(['pl.1a7fd42205674dd282d106f533f4bea6']),
    // Deezer: Rock Essentials
    SongList(['dz:1306931615']),
    // Classic Rock's Greatest Hits
    SongList(['RDCLAK5uy_nZiG9ehz_MQoWQxY5yElsLHCcG0tv9PRg']),
    // Apple: new-in-rock
    SongList(['pl.aea893d092ed40a393d217ced33bde62']),
    // Deezer: Hot New Rock
    SongList(['dz:1306978785']),
    // Massive Rock Hits
    SongList(['RDCLAK5uy_k7h5535MeHE8xmgHsrZx7HOKH4lb5vAfY']),
  ],
  'indie': [
    // Line Up: Indie + Alternative
    SongList(['RDCLAK5uy_n4oG0HK-gS2c_tstquxLhCBjs-CF2g8Qg']),
    // Apple: indie-anthems
    SongList(['pl.f33b77ef120e4cfdac94327b7a8dbec1']),
    // Deezer: Indie Rock Essentials
    SongList(['dz:8716319082']),
    // Indie Anthems
    SongList(['RDCLAK5uy_m9Rw_g5eCJtMhuRgP1eqU3H-XW7UL6uWQ']),
    // Apple: new-in-indie
    SongList(['pl.0046b98ff15b4b929b42d96ef4ec0efe']),
    // Deezer: New Alternative
    SongList(['dz:1402845615']),
    // Today's Indie Hits
    SongList(['RDCLAK5uy_m0Nsi5Jnn_g6qbvc7fywPRhEv1qN0PcMM']),
  ],
  'metal': [
    // Metal Hotlist
    SongList(['RDCLAK5uy_mk6AmqcHgCRhyJuYsQz5CCVdCF4SRGivs']),
    // Deezer: Metal Essentials
    SongList(['dz:2655390504']),
    // Essential Heavy Metal
    SongList(['RDCLAK5uy_lhO-w4BZWObj7daKVuBz_A2wORvjyBCZU']),
    // Deezer: Metal Hits
    SongList(['dz:1388965575']),
    // Metal Hits
    SongList(['RDCLAK5uy_nbgFAZAHrA9Wh3i9EGZFjFpBMuJNN_9mU']),
  ],
  'country': [
    // Country Hotlist
    SongList(['RDCLAK5uy_lJ8xZWiZj2GCw7MArjakb6b0zfvqwldps']),
    // Apple: todays-country
    SongList(['pl.87bb5b36a9bd49db8c975607452bfa2b']),
    // Deezer: Country Hits
    SongList(['dz:1130102843']),
    // Country Hits
    SongList(['RDCLAK5uy_lrj9qy29eJKUUvkLFw56PiEHq07rDHwkU']),
    // Country Gold
    SongList(['RDCLAK5uy_mbbXOpncqzTwV0ZzuGJAlYHjInTe9oWtw']),
  ],
  'latin': [
    // Latin Now
    SongList(['RDCLAK5uy_lOAAW-PX5XUed76iQefCxkOXd6m6ZvyiM']),
    // Apple: dale-reggaeton
    SongList(['pl.aa8915d9821d4bb3bf3b07c8301955c6']),
    // Deezer: Reggaeton Hits
    SongList(['dz:1273315391']),
    // Éxitos Latinos
    SongList(['RDCLAK5uy_k65HGS9qxq_UK6rXM0gh6tFGXcICif1_g']),
    // Apple: dale-play
    SongList(['pl.4b364b8b182f4115acbf6deb83bd5222']),
    // Deezer: Fuego Latino
    SongList(['dz:178699142']),
    // Hot Reggaeton
    SongList(['RDCLAK5uy_kV0Nh-OIcnh8LppyiFE4lhhWZEvaPQEOY']),
  ],
  'brazil': [
    // Diretoria Brazil Hits
    SongList(['RDCLAK5uy_kvnwY7lh8VQkr7uLLsFPB06mhIwKAljbE']),
    // Apple: pop-hits-brasil
    SongList(['pl.b95308a1e2d446b681360718b8ac4fa2']),
    // Deezer: Brasil Agora
    SongList(['dz:691969187']),
    // Essential MPB: The Sound of Brazil
    SongList(['RDCLAK5uy_lIvK11Uic1aglAcuCW1syYeMSWxkJCPug']),
    // Deezer: Toca MPB!
    SongList(['dz:1082898157']),
    // Trending Brazilian Funk
    SongList(['RDCLAK5uy_mrFf8MOdXpsgjmDPmy9UrarANZUJv4IOw']),
    // Today's Samba
    SongList(['RDCLAK5uy_lvFH0QOipIBy7eD-bKRQmuZ_0hwgGD09E']),
  ],
  'bongo': [
    // Eastern Flavour
    SongList(['RDCLAK5uy_lrm-vt2h1LsrJgc4Xgozc4FoBsCjHS7t4']),
    // Apple: bongo-flava
    SongList(['pl.a4fefab749bb4393b2255812c1fb2bb7']),
    // Apple: bongo-flava-essentials
    SongList(['pl.ef0ee30c3f494c9ba0b4774573de2890']),
  ],
  'rumba': [
    // C'est Makossa
    SongList(['RDCLAK5uy_mNY7jdVWFrJwPs3J_FxlLYcA-g5GuH9dI']),
    // Apple: soukous-essentials
    SongList(['pl.7f9e6ca0961a474cb44e10e2a5b83e08']),
    // Apple: ndombolo-essentials
    SongList(['pl.272b8d5e182d469a84b8f5a997aba783']),
    // Apple: feti-na-feti
    SongList(['pl.3b1ebf3ffbb74554955a11e7eaab0d58']),
  ],
  'k-pop': [
    // K-HITLIST
    SongList(['RDCLAK5uy_l7wbVbkC-dG5fyEQQsBfjm_z3dLAhYyvo']),
    // Apple: kpopwrld
    SongList(['pl.48229b41bbfc47d7af39dae8e8b5276e']),
    // Deezer: Top K-Pop
    SongList(['dz:4096400722']),
    // K-RISING
    SongList(['RDCLAK5uy_lxJoqDuhroQAeOd42owT2IKtZJYRpx5hw']),
    // All about K-Pop
    SongList(['RDCLAK5uy_lYcZ4MYVJGyRwpiW773f6tOgQGK8rqD9Q']),
  ],
  'j-pop': [
    // J-Hits!
    SongList(['RDCLAK5uy_nbK9qSkqYZvtMXH1fLCMmC1yn8HEm0W90']),
    // Apple: j-pop-now
    SongList(['pl.dc16cb58902342cba9711cbcd9bf2840']),
    // Deezer: Anime Hits
    SongList(['dz:5206929684']),
    // JAPANIQUE
    SongList(['RDCLAK5uy_lN7cCzqFOTV83PeDYGf_6N0DiMF4Pnl2E']),
    // Japan Big Hits
    SongList(['RDCLAK5uy_kDTLUEleq2B4vQB6JB5P1DApC4nRayHUs']),
  ],
  'jazz': [
    // Essential Jazz
    SongList(['RDCLAK5uy_m7EF_vYZXBhXNuduyXmhT00DYapc8cobs']),
    // Deezer: Jazz Essentials
    SongList(['dz:1615514485']),
    // Late Night Blues
    SongList(['RDCLAK5uy_kyynJJB9cOtVL1q2qcMR3te9qBWuHuEcs']),
    // Deezer: Blues Essentials
    SongList(['dz:1767932902']),
    // Classic Chicago Blues
    SongList(['RDCLAK5uy_ljVba2Q-nrSeVsdpsZDeZAFwlIu-yPOsc']),
    // Jazz Hotlist
    SongList(['RDCLAK5uy_klnZmBbgmGFVrCYSZMceEHODgK9YHfIt4']),
  ],
  'classical': [
    // Essential Classical
    SongList(['RDCLAK5uy_mv1P2oVguxLCIDXavV-jcDG1lQyukfSpo']),
    // Apple: the-works
    SongList(['pl.66c17ed5cc754856b944a9150483e375']),
    // Deezer: Classical Essentials
    SongList(['dz:747148961']),
    // Epic Film Scores
    SongList(['RDCLAK5uy_lwuEBboC99qPJNGXs0Um80VvHYNtxSTFg']),
    // Classical New & Timeless
    SongList(['RDCLAK5uy_mnJwDlxR05gYNAwsDSZYQNmI1eMm5qCYQ']),
  ],
  'chill': [
    // Lofi Loft
    SongList(['RDCLAK5uy_kb7EBi6y3GrtJri4_ZH56Ms786DFEimbM']),
    // Apple: beatstrumentals
    SongList(['pl.f54198ad42404535be13eabf3835fb22']),
    // Deezer: lofi hip-hop
    SongList(['dz:1306085715']),
    // deep chill
    SongList(['RDCLAK5uy_mPolD_J22gS1SKxufARWcTZd1UrAH_0ZI']),
    // Deezer: Ambient Essentials
    SongList(['dz:2228480442']),
    // Downtempo Instrumentals
    SongList(['RDCLAK5uy_k8GvsGbBT2D5lvGqOc6gAitzrcWVvecYI']),
  ],
};
