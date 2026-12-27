class LetterboxdProfileImports
  def initialize(profile)
    @profile = profile
  end

  def replace_feed(username, feed)
    @profile.with_lock do
      changed_account = @profile.letterboxd_name.present? && !@profile.letterboxd_name.casecmp?(username)
      imported = changed_account ? {} : @profile.letterboxd_import
      @profile.integration_items.where(provider: "letterboxd").delete_all if changed_account
      @profile.update!(letterboxd_name: username, letterboxd_feed: feed.entries,
        letterboxd_synced_at: Time.current, letterboxd_import: imported)
      replace_items("rss", feed.reviews)
    end
  end

  def replace_import(imported)
    @profile.with_lock do
      if imported.entries
        @profile.update!(letterboxd_import: @profile.letterboxd_import.merge(imported.type => imported.entries))
      end
      replace_items(imported.origin, imported.records) if imported.origin
    end
    imported.count
  end

  private

  def replace_items(origin, records)
    stored = @profile.integration_items.where(provider: "letterboxd", origin: origin)
    stored.delete_all
    records.each_slice(200) { |batch| stored.insert_all!(batch) }
  end
end
