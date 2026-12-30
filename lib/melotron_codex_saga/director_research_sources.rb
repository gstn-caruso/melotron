require_relative "screen_research_sources"
require_relative "director_relations_protocol"

module MelotronCodexSaga
  # Public-data-only queries. Candidate direction is aggregated before the
  # result limit so a co-director cannot disappear on the last result page.
  class DirectorResearchSources < ScreenResearchSources
    FILMOGRAPHY_LIMIT = 60
    RELATED_LIMIT = 24

    def filmography(seed)
      raise Unavailable unless QID.match?(seed.to_s)
      works, raw_count = director_rows(seed, related: false, limit: FILMOGRAPHY_LIMIT + 1)
      { "works" => works.first(FILMOGRAPHY_LIMIT), "truncated" => raw_count > FILMOGRAPHY_LIMIT }
    end

    def related(seed)
      raise Unavailable unless QID.match?(seed.to_s)
      director_rows(seed, related: true, limit: RELATED_LIMIT).first
    end

    private

    def director_rows(seed, related:, limit:)
      pattern = if related
        <<~SPARQL
          ?origin wdt:P57 wd:#{seed}; wdt:P921 ?subject.
          ?work wdt:P921 ?subject.
          FILTER NOT EXISTS { ?work wdt:P57 wd:#{seed}. }
        SPARQL
      else
        "?work wdt:P57 wd:#{seed}."
      end
      result = rows(<<~SPARQL, limit: limit)
        SELECT ?work ?workLabel ?imdb ?class ?year ?subject ?subjectLabel ?directors WHERE {
          {
            SELECT ?work ?imdb ?class ?subject (MIN(?releaseYear) AS ?year)
              (GROUP_CONCAT(DISTINCT STR(?director); separator="|") AS ?directors) WHERE {
              #{pattern}
              ?work wdt:P57 ?director; wdt:P345 ?imdb; wdt:P31 ?class.
              VALUES ?class { wd:Q11424 wd:Q5398426 }
              FILTER(REGEX(?imdb, "^tt[0-9]{7,10}$"))
              FILTER NOT EXISTS { ?work wdt:P345 ?otherImdb. FILTER(?otherImdb != ?imdb) }
              FILTER NOT EXISTS { ?duplicate wdt:P345 ?imdb. FILTER(?duplicate != ?work) }
              OPTIONAL { ?work wdt:P577 ?released. BIND(YEAR(?released) AS ?releaseYear) }
            } GROUP BY ?work ?imdb ?class ?subject
            ORDER BY DESC(?year) ?work ?subject LIMIT #{limit}
          }
          SERVICE wikibase:label { bd:serviceParam wikibase:language "es,en,mul". }
        }
      SPARQL
      candidates = result.group_by { |row| row.fetch("imdb", nil) }.filter_map do |id, matches|
        ids = matches.map { |row| qid(row["work"]) }.uniq
        names = matches.map { |row| row["workLabel"] }.uniq
        types = matches.map { |row| SCREEN_TYPES[qid(row["class"])] }.uniq
        years = matches.filter_map { |row| year(row["year"]) }.uniq
        sets = matches.map { |row| row["directors"].to_s.split("|").map { |value| qid(value) }.uniq.sort_by(&:to_s) }.uniq
        next unless ids.one? && ids.first && names.one? && text?(names.first, 160) && types.one? && sets.one? &&
          sets.first.none?(&:nil?) && sets.first.any? && sets.first.include?(seed) != related

        descriptor = { "id" => id, "kind" => types.first, "title" => names.first, "year" => (years.first if years.one?),
          "directors" => sets.first.map { |qid| { "provider" => "wikidata", "id" => qid } } }
        next unless DirectorRelationsProtocol.descriptor?(descriptor)
        candidate = descriptor.merge("qid" => ids.first)
        if related
          facts = matches.filter_map do |row|
            label = row["subjectLabel"]
            { "type" => "tag", "value" => label, "qid" => qid(row["subject"]) } if qid(row["subject"]) && text?(label, 80)
          end.uniq.first(8)
          next if facts.empty?

          candidate["facts"] = facts
        end
        candidate
      end
      [candidates, result.size]
    rescue KeyError, TypeError, NoMethodError
      raise Unavailable
    end
  end
end
