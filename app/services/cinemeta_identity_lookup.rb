require "uri"

class CinemetaIdentityLookup
  HOST = "v3-cinemeta.strem.io".freeze

  def initialize(&fetch_catalog)
    @fetch_catalog = fetch_catalog
  end

  def poster_id(entry)
    titles = [entry.title, entry.original_title].compact.flat_map do |title|
      [title, *short_title(title).split(/\s+-\s+/)]
    end
    resolve(entry.kind, titles) do |matches, title|
      matches = matches.select { |candidate| candidate["type"] == entry.kind }
      eligible = matches.select do |candidate|
        release_year = MediaText.year(candidate["releaseInfo"])
        entry.year ? release_year == entry.year : release_year && release_year <= Date.current.year
      end
      poster_match(matches, eligible, title)
    end
  end

  def movie_id(film)
    return unless film.year

    titles = [film.original_title, film.title].compact.flat_map do |title|
      short = short_title(title)
      [short, *short.split(/\s+-\s+/), short.split(", ").first]
    end
    resolve("movie", titles) do |matches, title|
      movie_match(matches, title, film.year)
    end
  end

  private

  def resolve(kind, titles)
    titles.compact.uniq.each do |title|
      query = URI.encode_uri_component(title)
      data = @fetch_catalog.call("/catalog/#{kind}/top/search=#{query}.json")
      matches = Array(data&.fetch("metas", [])).select { |candidate| ImdbItems::ID.match?(candidate["id"].to_s) }
      match = yield matches, title
      return match.fetch("id") if match
    end
    nil
  end

  def poster_match(matches, eligible, title)
    exact = exact_titles(eligible, title)
    return exact.first if exact.one?
    return if exact.many?

    # Cinemeta searches translated titles but may return the title in English.
    eligible.first if eligible.one? && eligible.first == matches.first
  end

  def movie_match(matches, title, year)
    same_year = matches.select { |candidate| MediaText.year(candidate["releaseInfo"]) == year }
    exact = exact_titles(same_year, title, strip_intro: true)
    return exact.first if exact.one?
    return same_year.first if same_year.one? && same_year.first == matches.first

    adjacent = matches.select do |candidate|
      release_year = MediaText.year(candidate["releaseInfo"])
      release_year && (release_year - year).abs == 1
    end
    adjacent = exact_titles(adjacent, title, strip_intro: true)
    adjacent.first if same_year.empty? && adjacent.one? && adjacent.first == matches.first
  end

  def exact_titles(matches, title, strip_intro: false)
    key = title_key(title, strip_intro: strip_intro)
    matches.select { |candidate| title_key(candidate["name"], strip_intro: strip_intro) == key }
  end

  def short_title(title)
    title.sub(/\s+\([^()]*\z/, "")
  end

  def title_key(title, strip_intro:)
    normalized = MediaText.normalize(title)
    normalized = normalized.sub(/\Aeste es /, "") if strip_intro
    normalized.sub(/\A(?:the|el|la|los|las) /, "").delete(" ")
  end
end
