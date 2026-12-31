# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_31_133600) do
  create_table "catalog_recommendations", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.string "source_key", null: false
    t.json "selections", default: {}, null: false
    t.datetime "generated_at", null: false
    t.index ["profile_id", "source_key"], name: "index_catalog_recommendations_on_profile_id_and_source_key", unique: true
  end

  create_table "catalog_saga_members", force: :cascade do |t|
    t.integer "catalog_saga_id", null: false
    t.integer "media_item_id"
    t.integer "media_collection_id"
    t.string "role", null: false
    t.string "decision", default: "auto", null: false
    t.string "evidence", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["catalog_saga_id", "media_collection_id"], name: "idx_on_catalog_saga_id_media_collection_id_8e112005a3", unique: true
    t.index ["catalog_saga_id", "media_item_id"], name: "idx_on_catalog_saga_id_media_item_id_1d6442a453", unique: true
    t.index ["catalog_saga_id"], name: "index_catalog_saga_members_on_catalog_saga_id"
    t.index ["media_collection_id"], name: "index_catalog_saga_members_on_media_collection_id"
    t.index ["media_item_id"], name: "index_catalog_saga_members_on_media_item_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "saga_member_one_entry"
  end

  create_table "catalog_sagas", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "root_path", null: false
    t.string "title", null: false
    t.text "summary"
    t.json "editorial_order", default: [], null: false
    t.string "cover_reference"
    t.string "manual_title"
    t.text "manual_summary"
    t.string "manual_cover_reference"
    t.string "input_signature"
    t.string "request_token"
    t.string "generation_state", default: "idle", null: false
    t.string "generation_error"
    t.datetime "requested_at"
    t.datetime "enqueued_at"
    t.datetime "started_at"
    t.datetime "generated_at"
    t.integer "enqueue_attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "metadata_identity"
    t.index ["generation_state", "requested_at"], name: "index_catalog_sagas_on_generation_state_and_requested_at"
    t.index ["source_key", "metadata_identity"], name: "index_catalog_sagas_on_source_key_and_metadata_identity", unique: true
    t.index ["source_key", "root_path"], name: "index_catalog_sagas_on_source_key_and_root_path", unique: true
  end

  create_table "catalog_section_plans", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "surface", null: false
    t.string "locale", null: false
    t.date "period", null: false
    t.string "state", default: "idle", null: false
    t.string "request_signature"
    t.string "request_token"
    t.datetime "requested_at"
    t.datetime "enqueued_at"
    t.datetime "started_at"
    t.integer "enqueue_attempts", default: 0, null: false
    t.string "failure"
    t.json "published_payload", default: {}, null: false
    t.integer "published_version", default: 1, null: false
    t.string "published_signature"
    t.string "published_model"
    t.datetime "generated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_key", "surface", "locale", "period"], name: "index_section_plans_on_scope_and_period", unique: true
    t.index ["state", "requested_at"], name: "index_catalog_section_plans_on_state_and_requested_at"
  end

  create_table "catalog_work_designs", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "reference", null: false
    t.string "locale", null: false
    t.string "identity_digest", null: false
    t.string "input_signature", null: false
    t.string "request_token"
    t.string "generation_state", default: "idle", null: false
    t.string "generation_error"
    t.datetime "requested_at"
    t.datetime "started_at"
    t.string "published_identity_digest"
    t.string "published_signature"
    t.json "published_payload"
    t.string "published_model"
    t.datetime "generated_at"
    t.string "artifact_digest"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "poster_snapshot"
    t.index ["source_key", "reference", "locale"], name: "idx_on_source_key_reference_locale_4c257fbb9a", unique: true
  end

  create_table "collection_favorites", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.integer "media_collection_id", null: false
    t.index ["media_collection_id"], name: "index_collection_favorites_on_media_collection_id"
    t.index ["profile_id", "media_collection_id"], name: "idx_on_profile_id_media_collection_id_1ba243e2e6", unique: true
  end

  create_table "concert_favorites", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.integer "media_item_id", null: false
    t.string "concert_key"
    t.index ["media_item_id"], name: "index_concert_favorites_on_media_item_id"
    t.index ["profile_id", "concert_key"], name: "index_concert_favorites_on_profile_id_and_concert_key", unique: true
    t.index ["profile_id", "media_item_id"], name: "index_concert_favorites_on_profile_id_and_media_item_id", unique: true
  end

  create_table "concert_key_aliases", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "legacy_key", null: false
    t.string "canonical_key", null: false
    t.integer "media_item_id", null: false
    t.index ["media_item_id"], name: "index_concert_key_aliases_on_media_item_id"
    t.index ["source_key", "canonical_key"], name: "index_concert_key_aliases_on_source_key_and_canonical_key"
    t.index ["source_key", "legacy_key"], name: "index_concert_key_aliases_on_source_key_and_legacy_key", unique: true
    t.check_constraint "legacy_key <> canonical_key", name: "concert_alias_different_keys"
  end

  create_table "director_relation_plans", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "provider", null: false
    t.string "person_id", null: false
    t.string "state", default: "idle", null: false
    t.boolean "blocking_failure", default: false, null: false
    t.string "signature"
    t.string "request_token"
    t.json "publication"
    t.datetime "checked_at"
    t.datetime "attempted_at"
    t.datetime "generated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_key", "provider", "person_id"], name: "idx_on_source_key_provider_person_id_9358d95077", unique: true
  end

  create_table "film_sources", force: :cascade do |t|
    t.integer "media_item_id"
    t.string "media_identity", null: false
    t.string "provider", null: false
    t.string "origin", null: false
    t.string "url", null: false
    t.string "origin_url"
    t.float "rating"
    t.date "rating_date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "media_collection_id"
    t.index ["media_collection_id", "provider", "origin"], name: "idx_on_media_collection_id_provider_origin_6e0ede98b1", unique: true
    t.index ["media_collection_id"], name: "index_film_sources_on_media_collection_id"
    t.index ["media_item_id", "provider", "origin"], name: "index_film_sources_on_media_item_id_and_provider_and_origin", unique: true
    t.index ["media_item_id"], name: "index_film_sources_on_media_item_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "film_sources_one_title"
  end

  create_table "imdb_match_decisions", force: :cascade do |t|
    t.integer "media_item_id"
    t.integer "media_collection_id"
    t.string "media_identity", null: false
    t.string "imdb_id", null: false
    t.string "status", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_collection_id", "media_identity", "imdb_id"], name: "imdb_match_decisions_unique_collection", unique: true
    t.index ["media_collection_id", "media_identity"], name: "imdb_match_decisions_confirmed_collection", unique: true, where: "status = 'confirmed' AND media_collection_id IS NOT NULL"
    t.index ["media_collection_id"], name: "index_imdb_match_decisions_on_media_collection_id"
    t.index ["media_item_id", "media_identity", "imdb_id"], name: "imdb_match_decisions_unique_item", unique: true
    t.index ["media_item_id", "media_identity"], name: "imdb_match_decisions_confirmed_item", unique: true, where: "status = 'confirmed' AND media_item_id IS NOT NULL"
    t.index ["media_item_id"], name: "index_imdb_match_decisions_on_media_item_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "imdb_match_decisions_one_title"
    t.check_constraint "status IN ('confirmed', 'rejected')", name: "imdb_match_decisions_status"
  end

  create_table "imdb_rating_observations", force: :cascade do |t|
    t.string "imdb_id", null: false
    t.date "observed_on", null: false
    t.datetime "observed_at", null: false
    t.decimal "rating", precision: 3, scale: 1, null: false
    t.integer "votes", null: false
    t.index ["imdb_id", "observed_on"], name: "index_imdb_rating_observations_on_imdb_id_and_observed_on", unique: true
    t.check_constraint "rating >= 1 AND rating <= 10", name: "imdb_rating_observations_valid_rating"
    t.check_constraint "votes > 0", name: "imdb_rating_observations_positive_votes"
  end

  create_table "imdb_title_matches", force: :cascade do |t|
    t.integer "media_item_id"
    t.string "media_identity", null: false
    t.string "imdb_id", null: false
    t.float "rating"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "media_collection_id"
    t.index ["media_collection_id"], name: "index_imdb_title_matches_on_media_collection_id", unique: true
    t.index ["media_item_id"], name: "index_imdb_title_matches_on_media_item_id", unique: true
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "imdb_title_matches_one_title"
  end

  create_table "integration_items", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.string "provider", null: false
    t.string "origin", null: false
    t.string "kind", null: false
    t.string "title", null: false
    t.text "body", null: false
    t.string "url"
    t.datetime "occurred_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profile_id", "provider", "occurred_at"], name: "idx_on_profile_id_provider_occurred_at_7e0bdffd6b"
    t.index ["profile_id", "provider", "origin"], name: "index_integration_items_on_profile_id_and_provider_and_origin"
  end

  create_table "library_audit_observations", force: :cascade do |t|
    t.integer "media_item_id", null: false
    t.bigint "byte_size", null: false
    t.datetime "file_modified_at", null: false
    t.string "status"
    t.datetime "checked_at"
    t.string "sha256"
    t.datetime "checksum_checked_at"
    t.datetime "playback_failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_item_id"], name: "index_library_audit_observations_on_media_item_id", unique: true
  end

  create_table "library_audit_runs", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "status", default: "queued", null: false
    t.bigint "requested_item_id"
    t.boolean "verify_checksum", default: false, null: false
    t.integer "checked_count", default: 0, null: false
    t.string "error_code"
    t.string "active_job_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_key", "id"], name: "index_library_audit_runs_on_source_key_and_id"
    t.index ["source_key"], name: "one_active_library_audit_per_source", unique: true, where: "status IN ('queued', 'running')"
  end

  create_table "library_indexes", force: :cascade do |t|
    t.string "source_key", null: false
    t.json "folders", default: [], null: false
    t.string "scan_token"
    t.index ["source_key"], name: "index_library_indexes_on_source_key", unique: true
  end

  create_table "library_refresh_runs", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "status", default: "queued", null: false
    t.boolean "enrich", default: true, null: false
    t.json "result", default: {}, null: false
    t.string "active_job_id"
    t.string "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_key", "id"], name: "index_library_refresh_runs_on_source_key_and_id"
    t.index ["source_key"], name: "one_active_library_refresh_per_source", unique: true, where: "status IN ('queued', 'running')"
  end

  create_table "local_music_relation_plans", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "reference", null: false
    t.string "state", default: "idle", null: false
    t.boolean "dirty", default: false, null: false
    t.string "request_token"
    t.string "signature"
    t.string "seed_signature"
    t.json "publication"
    t.datetime "generated_at"
    t.datetime "enqueued_at"
    t.integer "enqueue_attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_key", "reference"], name: "index_local_music_relation_plans_on_source_key_and_reference", unique: true
  end

  create_table "media_activities", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.integer "media_item_id", null: false
    t.float "position", default: 0.0, null: false
    t.float "duration", default: 0.0, null: false
    t.datetime "played_at"
    t.boolean "completed", default: false, null: false
    t.boolean "favorite", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "completed_at"
    t.float "rating"
    t.text "review"
    t.boolean "review_spoilers", default: false, null: false
    t.json "letterboxd_publication", default: {}, null: false
    t.string "subtitle_track"
    t.string "progress_session"
    t.bigint "progress_sequence"
    t.boolean "continue_dismissed", default: false, null: false
    t.boolean "manual_watched"
    t.integer "progress_revision", default: 0, null: false
    t.string "movie_reaction"
    t.boolean "movie_hidden", default: false, null: false
    t.json "playback_coverage", default: {}, null: false
    t.index ["media_item_id"], name: "index_media_activities_on_media_item_id"
    t.index ["profile_id", "media_item_id"], name: "index_media_activities_on_profile_id_and_media_item_id", unique: true
    t.index ["profile_id"], name: "index_media_activities_on_profile_id"
  end

  create_table "media_collections", force: :cascade do |t|
    t.string "source_key", null: false
    t.string "relative_path", null: false
    t.string "kind", null: false
    t.string "category", null: false
    t.string "title", null: false
    t.string "search_text", null: false
    t.string "artist"
    t.integer "year"
    t.text "description"
    t.string "artwork_path"
    t.string "scan_token", null: false
    t.boolean "available", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "original_title"
    t.string "imdb_id"
    t.float "imdb_rating"
    t.json "nfo_metadata", default: {}, null: false
    t.json "catalog_metadata", default: {}, null: false
    t.string "artist_key"
    t.json "manual_metadata", default: {}, null: false
    t.text "manual_search_text", default: "", null: false
    t.string "manual_artist_key"
    t.string "distribution"
    t.string "distribution_source_url"
    t.json "editorial_overview"
    t.string "series_slug"
    t.json "home_theme", default: {}, null: false
    t.json "brief_synopses", default: {}, null: false
    t.index ["source_key", "artist_key"], name: "index_media_collections_on_source_key_and_artist_key"
    t.index ["source_key", "available", "kind"], name: "index_media_collections_on_source_key_and_available_and_kind"
    t.index ["source_key", "manual_artist_key"], name: "index_media_collections_on_source_key_and_manual_artist_key"
    t.index ["source_key", "relative_path"], name: "index_media_collections_on_source_key_and_relative_path", unique: true
    t.index ["source_key", "series_slug"], name: "index_media_collections_on_source_key_and_series_slug", unique: true
  end

  create_table "media_comments", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.integer "media_item_id"
    t.integer "media_collection_id"
    t.text "body", null: false
    t.boolean "spoilers", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_collection_id"], name: "index_media_comments_on_media_collection_id"
    t.index ["media_item_id"], name: "index_media_comments_on_media_item_id"
    t.index ["profile_id"], name: "index_media_comments_on_profile_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "media_comments_one_title"
  end

  create_table "media_file_metadata", force: :cascade do |t|
    t.integer "media_item_id", null: false
    t.bigint "byte_size", null: false
    t.datetime "file_modified_at", null: false
    t.json "data", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_item_id"], name: "index_media_file_metadata_on_media_item_id", unique: true
  end

  create_table "media_items", force: :cascade do |t|
    t.integer "media_collection_id"
    t.string "source_key", null: false
    t.string "relative_path", null: false
    t.string "kind", null: false
    t.string "category", null: false
    t.string "title", null: false
    t.string "search_text", null: false
    t.string "original_title"
    t.string "artist"
    t.integer "year"
    t.integer "season"
    t.integer "episode"
    t.integer "track"
    t.text "description"
    t.json "genres", default: [], null: false
    t.string "artwork_path"
    t.json "subtitles", default: [], null: false
    t.bigint "byte_size", null: false
    t.datetime "file_modified_at", null: false
    t.string "scan_token", null: false
    t.boolean "available", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "imdb_id"
    t.integer "tmdb_id"
    t.float "imdb_rating"
    t.integer "disc"
    t.json "localized_descriptions", default: {}, null: false
    t.json "wikipedia_synopses", default: {}, null: false
    t.json "nfo_metadata", default: {}, null: false
    t.json "catalog_metadata", default: {}, null: false
    t.string "artist_key"
    t.json "manual_metadata", default: {}, null: false
    t.text "manual_search_text", default: "", null: false
    t.string "manual_artist_key"
    t.string "movie_slug"
    t.json "home_theme", default: {}, null: false
    t.json "brief_synopses", default: {}, null: false
    t.index ["media_collection_id"], name: "index_media_items_on_media_collection_id"
    t.index ["source_key", "artist_key"], name: "index_media_items_on_source_key_and_artist_key"
    t.index ["source_key", "available", "kind"], name: "index_media_items_on_source_key_and_available_and_kind"
    t.index ["source_key", "manual_artist_key"], name: "index_media_items_on_source_key_and_manual_artist_key"
    t.index ["source_key", "movie_slug"], name: "index_media_items_on_source_key_and_movie_slug", unique: true
    t.index ["source_key", "relative_path"], name: "index_media_items_on_source_key_and_relative_path", unique: true
  end

  create_table "media_ratings", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.integer "media_item_id"
    t.integer "media_collection_id"
    t.float "rating", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_collection_id", "profile_id"], name: "index_media_ratings_on_media_collection_id_and_profile_id", unique: true
    t.index ["media_item_id", "profile_id"], name: "index_media_ratings_on_media_item_id_and_profile_id", unique: true
    t.index ["profile_id"], name: "index_media_ratings_on_profile_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "media_ratings_one_title"
  end

  create_table "music_playlist_entries", force: :cascade do |t|
    t.integer "music_playlist_id", null: false
    t.integer "media_item_id", null: false
    t.integer "position", null: false
    t.index ["media_item_id"], name: "index_music_playlist_entries_on_media_item_id"
    t.index ["music_playlist_id", "position"], name: "index_music_playlist_entries_on_music_playlist_id_and_position", unique: true
    t.index ["music_playlist_id"], name: "index_music_playlist_entries_on_music_playlist_id"
    t.check_constraint "position > 0", name: "music_playlist_entries_positive_position"
  end

  create_table "music_playlists", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.string "source_key", null: false
    t.string "title", null: false
    t.binary "cover_data"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profile_id", "source_key"], name: "index_music_playlists_on_profile_id_and_source_key"
    t.index ["profile_id"], name: "index_music_playlists_on_profile_id"
  end

  create_table "personal_collection_entries", force: :cascade do |t|
    t.integer "personal_collection_id", null: false
    t.integer "media_item_id"
    t.integer "media_collection_id"
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_collection_id"], name: "index_personal_collection_entries_on_media_collection_id"
    t.index ["media_item_id"], name: "index_personal_collection_entries_on_media_item_id"
    t.index ["personal_collection_id", "media_collection_id"], name: "personal_collection_entries_unique_collection", unique: true
    t.index ["personal_collection_id", "media_item_id"], name: "personal_collection_entries_unique_item", unique: true
    t.index ["personal_collection_id", "position"], name: "personal_collection_entries_order"
    t.index ["personal_collection_id"], name: "index_personal_collection_entries_on_personal_collection_id"
    t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "personal_collection_entries_one_title"
    t.check_constraint "position > 0", name: "personal_collection_entries_positive_position"
  end

  create_table "personal_collections", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "profile_id, lower(name)", name: "index_personal_collections_on_profile_and_name", unique: true
    t.index ["profile_id"], name: "index_personal_collections_on_profile_id"
  end

  create_table "playback_consumptions", force: :cascade do |t|
    t.integer "media_activity_id", null: false
    t.string "playback_id", null: false
    t.date "month", null: false
    t.bigint "milliseconds", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_activity_id", "playback_id", "month"], name: "idx_playback_consumptions_identity", unique: true
  end

  create_table "profiles", force: :cascade do |t|
    t.string "name", null: false
    t.string "color", default: "amber", null: false
    t.string "lastfm_name"
    t.json "lastfm_artists", default: [], null: false
    t.datetime "lastfm_synced_at"
    t.string "letterboxd_name"
    t.json "letterboxd_feed", default: [], null: false
    t.json "letterboxd_import", default: {}, null: false
    t.datetime "letterboxd_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "password_digest"
    t.string "avatar", default: "astronaut", null: false
    t.text "lastfm_api_key"
    t.text "lastfm_api_secret"
    t.text "letterboxd_oauth"
    t.json "imdb_import", default: {}, null: false
    t.string "accent_color"
    t.integer "favorites_revision", default: 0, null: false
    t.index ["name"], name: "index_profiles_on_name", unique: true
  end

  create_table "public_work_research_attempts", force: :cascade do |t|
    t.integer "public_work_research_id", null: false
    t.string "request_token", null: false
    t.string "state", default: "running", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.boolean "turn_started"
    t.json "tokens"
    t.datetime "reviewed_at"
    t.string "reviewed_failure_code"
    t.index ["public_work_research_id"], name: "index_public_work_research_attempts_on_public_work_research_id"
    t.index ["request_token"], name: "index_public_work_research_attempts_on_request_token", unique: true
    t.index ["started_at"], name: "index_public_work_research_attempts_on_started_at"
  end

  create_table "public_work_researches", force: :cascade do |t|
    t.string "seed_kind", null: false
    t.string "seed_id", null: false
    t.string "state", default: "idle", null: false
    t.string "request_token"
    t.string "input_signature"
    t.datetime "attempted_at"
    t.datetime "published_at"
    t.json "result"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "blocking_failure", default: false, null: false
    t.index ["seed_kind", "seed_id"], name: "index_public_work_researches_on_seed_kind_and_seed_id", unique: true
  end

  create_table "stremio_addons", force: :cascade do |t|
    t.string "name", null: false
    t.string "manifest_url", null: false
    t.string "video_origin"
    t.boolean "enabled", default: false, null: false
    t.boolean "authorized", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["manifest_url"], name: "index_stremio_addons_on_manifest_url", unique: true
  end

  create_table "television_channel_candidates", force: :cascade do |t|
    t.string "country", null: false
    t.string "qid", null: false
    t.string "name", null: false
    t.string "official_url", null: false
    t.string "provider", null: false
    t.string "provider_id", null: false
    t.string "source_url", null: false
    t.string "state", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["country", "provider", "provider_id"], name: "index_tv_candidates_identity", unique: true
  end

  create_table "television_channels", force: :cascade do |t|
    t.string "country", null: false
    t.string "name", null: false
    t.string "official_url", null: false
    t.string "stream_url"
    t.string "youtube_id"
    t.string "official_embed"
    t.boolean "authorized", default: false, null: false
    t.boolean "enabled", default: true, null: false
    t.string "seed_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["country", "official_url"], name: "index_television_channels_on_country_and_official_url", unique: true
    t.index ["seed_key"], name: "index_television_channels_on_seed_key", unique: true
  end

  create_table "television_research_attempts", force: :cascade do |t|
    t.string "country", null: false
    t.string "state", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.string "cursor_start"
    t.string "cursor_next"
    t.string "observation_digest"
    t.json "observed_identities"
    t.boolean "blocking_failure", default: false, null: false
    t.boolean "turn_started"
    t.json "tokens"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["country", "cursor_start", "state", "id"], name: "index_tv_attempt_page_observation"
    t.index ["country", "started_at"], name: "index_television_research_attempts_on_country_and_started_at"
    t.index ["started_at"], name: "index_television_research_attempts_on_started_at"
  end

  create_table "track_listens", force: :cascade do |t|
    t.integer "media_activity_id", null: false
    t.string "playback_id"
    t.datetime "created_at", null: false
    t.index ["media_activity_id", "playback_id"], name: "index_track_listens_on_media_activity_id_and_playback_id", unique: true
  end

  create_table "weekly_editions", force: :cascade do |t|
    t.integer "profile_id", null: false
    t.string "source_key", null: false
    t.date "week", null: false
    t.json "shelves", default: [], null: false
    t.datetime "requested_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "locale", default: "es", null: false
    t.index ["profile_id", "source_key", "week", "locale"], name: "idx_on_profile_id_source_key_week_locale_a52020400e", unique: true
    t.index ["profile_id"], name: "index_weekly_editions_on_profile_id"
  end

  add_foreign_key "catalog_recommendations", "profiles"
  add_foreign_key "catalog_saga_members", "catalog_sagas", on_delete: :cascade
  add_foreign_key "catalog_saga_members", "media_collections", on_delete: :cascade
  add_foreign_key "catalog_saga_members", "media_items", on_delete: :cascade
  add_foreign_key "collection_favorites", "media_collections"
  add_foreign_key "collection_favorites", "profiles"
  add_foreign_key "concert_favorites", "media_items"
  add_foreign_key "concert_favorites", "profiles"
  add_foreign_key "concert_key_aliases", "media_items", on_delete: :cascade
  add_foreign_key "film_sources", "media_collections"
  add_foreign_key "film_sources", "media_items"
  add_foreign_key "imdb_match_decisions", "media_collections"
  add_foreign_key "imdb_match_decisions", "media_items"
  add_foreign_key "imdb_title_matches", "media_collections"
  add_foreign_key "imdb_title_matches", "media_items"
  add_foreign_key "integration_items", "profiles"
  add_foreign_key "library_audit_observations", "media_items", on_delete: :cascade
  add_foreign_key "media_activities", "media_items"
  add_foreign_key "media_activities", "profiles"
  add_foreign_key "media_comments", "media_collections"
  add_foreign_key "media_comments", "media_items"
  add_foreign_key "media_comments", "profiles"
  add_foreign_key "media_file_metadata", "media_items"
  add_foreign_key "media_items", "media_collections"
  add_foreign_key "media_ratings", "media_collections"
  add_foreign_key "media_ratings", "media_items"
  add_foreign_key "media_ratings", "profiles"
  add_foreign_key "music_playlist_entries", "media_items", on_delete: :cascade
  add_foreign_key "music_playlist_entries", "music_playlists", on_delete: :cascade
  add_foreign_key "music_playlists", "profiles", on_delete: :cascade
  add_foreign_key "personal_collection_entries", "media_collections", on_delete: :cascade
  add_foreign_key "personal_collection_entries", "media_items", on_delete: :cascade
  add_foreign_key "personal_collection_entries", "personal_collections", on_delete: :cascade
  add_foreign_key "personal_collections", "profiles", on_delete: :cascade
  add_foreign_key "playback_consumptions", "media_activities"
  add_foreign_key "public_work_research_attempts", "public_work_researches"
  add_foreign_key "track_listens", "media_activities"
  add_foreign_key "weekly_editions", "profiles"
end
