require "nokogiri"

class NfoMetadataReader
  def read(path)
    return {} unless File.lstat(path).file? && File.size(path) <= 256.kilobytes

    xml = Nokogiri::XML(File.read(path)) { |config| config.nonet }
    node = xml.root
    return {} unless node

    descriptions = node.xpath("./plot | ./synopsis | ./review | ./outline")
    {
      title: node.at_xpath("./title")&.text&.strip,
      original_title: node.at_xpath("./originaltitle")&.text&.strip,
      artist: node.at_xpath("./artist")&.text&.strip,
      year: node.at_xpath("./year | ./premiered")&.text&.strip,
      description: descriptions.first&.text&.strip,
      genres: node.xpath("./genre").map { |genre| genre.text.strip }.reject(&:empty?),
      catalog_metadata: catalog_metadata(node),
      imdb_id: ImdbItems.id_from(node.at_xpath('./uniqueid[@type="imdb"] | ./imdbid | ./id')&.text),
      tmdb_id: node.at_xpath('./uniqueid[@type="tmdb"] | ./tmdbid')&.text.to_i.nonzero?,
      imdb_rating: ImdbItems.community_rating(node.at_xpath('./ratings/rating[@name="imdb"]/value')&.text)
    }.merge(description_languages(descriptions))
  rescue Nokogiri::XML::SyntaxError
    {}
  end

  private

  def catalog_metadata(node)
    credits = CatalogMetadata::CREDIT_GROUPS.to_h do |group|
      people = node.xpath("./#{group}").filter_map do |credit|
        name = (credit.at_xpath("./name")&.text || credit.xpath("./text()").map(&:text).join).squish.presence
        role = credit.at_xpath("./role")&.text&.squish&.presence
        person = screen_person(credit) if ScreenPersonIdentity::ROLES.include?(group)
        { "name" => name, "role" => role, "person" => person&.attributes }.compact if name
      end
      [group, people]
    end
    credits["cast"] += node.xpath("./actor").filter_map do |actor|
      name = actor.at_xpath("./name")&.text&.squish&.presence
      role = actor.at_xpath("./role")&.text&.squish&.presence
      { "name" => name, "role" => role, "person" => screen_person(actor)&.attributes }.compact if name
    end
    sets = node.name == "movie" ? node.xpath("./set/name").map { |name| name.text.squish }.uniq : []
    set = sets.first if sets.one? && CatalogSagaRelationship.valid_title?(sets.first)
    countries = node.xpath("./country").map { |country| country.text.squish }.reject(&:empty?)
    { "tags" => node.xpath("./tag").map { |tag| tag.text.squish }.reject(&:empty?),
      "genres" => node.xpath("./genre").map { |genre| genre.text.squish }.reject(&:empty?),
      "countries" => countries.presence, "movie_set" => set,
      "credits" => credits.reject { |_, people| people.empty? } }.compact
  end

  def screen_person(node)
    identifiers = node.xpath("./uniqueid[@type]").filter_map do |identifier|
      ScreenPersonIdentity.parse("provider" => identifier["type"], "id" => identifier.text.strip)
    end.uniq
    ScreenPersonIdentity::IDENTIFIERS.each_key do |provider|
      candidates = identifiers.select { |identity| identity.provider == provider }
      return candidates.first if candidates.one?
    end
    nil
  end

  def description_languages(descriptions)
    translations = {}
    unlabeled = nil
    descriptions.each do |node|
      text = node.text.strip.presence
      next unless text

      language = node.lang.presence || node["lang"].presence
      if language
        code = language.downcase.split(/[-_]/).first
        translations[code] ||= text
      else
        unlabeled ||= text
      end
    end
    { localized_descriptions: translations, unlabeled_description: unlabeled }
  end
end
