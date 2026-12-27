class ProfileSources
  Error = ProfileSourceError

  def initialize(profile, download: ProfileSourceDownload.new)
    @profile = profile
    @download = download
  end

  def sync_lastfm(username = @profile.lastfm_name)
    artists = lastfm_client.top_artists(username)
    @profile.update!(lastfm_name: username, lastfm_artists: artists, lastfm_synced_at: Time.current)
  end

  def authenticate_lastfm(token)
    sync_lastfm(lastfm_client.authenticate(token))
  end

  def sync_letterboxd(username = @profile.letterboxd_name)
    feed = LetterboxdFeedReader.new(download: @download).fetch(username)
    LetterboxdProfileImports.new(@profile).replace_feed(username, feed)
  end

  def import_letterboxd(upload)
    imported = LetterboxdCsvReader.new.read(upload)
    LetterboxdProfileImports.new(@profile).replace_import(imported)
  end

  private

  def lastfm_client
    LastfmProfileClient.new(api_key: @profile.lastfm_api_key, api_secret: @profile.lastfm_api_secret,
      download: @download)
  end
end
