class MetadataSyncConfig {
  // 1. GitHub Configuration
  static const String githubUsername = "BENJAMINDARKO";
  static const String repoName = "zyp_music";
  static const String branch = "main";

  // 2. jsDelivr CDN URLs (Linked directly to your main branch files)
  static const String proximityMatrixCdnUrl = 
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/genre_proximity_matrix.json";
      
  static const String normalizationCdnUrl = 
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/genre_normalization.json";
      
  static const String artistsMatrixCdnUrl =
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/artists_matrix.json";

  static const String countryRegionCdnUrl =
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/country_to_region.json";

  // 2b. jsDelivr CDN URLs for the curator-approved artist blocklists
  // (DJ-mix misclassification + AI-generated content). Mirrors the
  // assets/data/*.json pattern; the bundled fallback ships an empty
  // `{"artists": []}` so the app boots cleanly before the first sync.
  static const String djMixBlocklistCdnUrl =
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/dj_mix_artist_blocklist.json";

  static const String aiArtistBlocklistCdnUrl =
      "https://cdn.jsdelivr.net/gh/$githubUsername/$repoName@$branch/assets/data/ai_artist_blocklist.json";

  // 3. Supabase Credentials
  static const String supabaseUrl = "https://wltbtvzmljsdoqvlthyw.supabase.co";
  static const String supabaseAnonKey = "sb_publishable_VeUpNYJHUsSwVxmJfCx4AQ_bpQ9r_B_";
  
  // Local document storage keys
  static const String proximityFilename = "dynamic_genre_proximity_matrix.json";
  static const String normalizationFilename = "dynamic_genre_normalization.json";
  static const String countryRegionFilename = "dynamic_country_to_region.json";
  static const String artistsFilename = "dynamic_artists_matrix.json";

  // Local document-storage filenames for the synced blocklists. The
  // dynamic file is written by [DynamicMetadataSyncService] under
  // getApplicationDocumentsDirectory() and read by
  // [ContentModerationService] at boot, with a bundled-asset fallback
  // when the dynamic file isn't present yet (fresh install).
  static const String djMixBlocklistFilename =
      "dynamic_dj_mix_artist_blocklist.json";
  static const String aiArtistBlocklistFilename =
      "dynamic_ai_artist_blocklist.json";
}
