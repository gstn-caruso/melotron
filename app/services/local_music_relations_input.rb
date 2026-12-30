require Rails.root.join("lib/melotron_codex_saga/local_music_relations_protocol")
require "digest"

class LocalMusicRelationsInput
  CONTRACT = MelotronCodexSaga::LocalMusicRelationsProtocol
  WEIGHTS = {"artist"=>4,"genre"=>2,"tag"=>5,"performer"=>5,"composer"=>5,"arranger"=>4,"producer"=>4,"label"=>1}.freeze
  attr_reader :seed, :candidates

  def self.reference(entry)
    "#{entry.is_a?(MediaCollection) ? 'collection' : 'item'}:#{entry.id}"
  end

  def self.resolve(source,ref)
    return unless CONTRACT.reference?(ref)
    type,id=ref.split(":")
    scope=type=="collection" ? MediaCollection.in_source(source).where(kind:"album") : MediaItem.in_source(source).where(kind:"track",media_collection_id:nil)
    scope.find_by(id:id)
  end

  def initialize(source:, entry:)
    @source,@entry=source,entry
    @seed=descriptor(entry)
    @candidates=[]
    return unless @seed
    seed_features=features(entry)
    entries=MediaCollection.in_source(source).where(kind:"album").to_a +
      MediaItem.in_source(source).where(kind:"track",media_collection_id:nil).to_a
    rows=entries.reject { |candidate| self.class.reference(candidate)==@seed["ref"] || title_key(candidate)==title_key(entry) }.filter_map do |candidate|
      description=descriptor(candidate)
      next unless description
      matches=matched(seed_features,features(candidate))
      next unless matches.any? { |fact| CONTRACT.strong_fact?(fact["type"]) }
      [description.merge("facts"=>matches),matches.sum { |fact| WEIGHTS.fetch(fact["type"],1) }]
    end
    seen=Hash.new(0)
    @candidates=rows.sort_by { |row,score| [-score,row["title"],row["ref"]] }
      .uniq { |row,_| [MediaText.normalize(row["title"]),MediaText.normalize(row["artist"]),row["year"]] }.filter_map do |row,_|
      key=MediaText.normalize(row["artist"])
      row if (seen[key]+=1)<=4
    end.first(CONTRACT::MAX_CANDIDATES)
  end

  def empty? = seed.nil? || candidates.empty?
  def inventory = CONTRACT.inventory(CONTRACT.request(seed:seed,candidates:candidates))
  def signature = Digest::SHA256.hexdigest([seed,candidates].to_json)
  def seed_signature = self.class.seed_signature(@entry)
  def self.seed_signature(entry)
    projection=allocate
    Digest::SHA256.hexdigest([projection.descriptor(entry),projection.features(entry)].to_json)
  end

  def self.valid_card(source,entry,card)
    return unless card.is_a?(Hash)
    candidate=resolve(source,card.fetch("ref"))
    return unless candidate
    checker=allocate
    return if checker.title_key(candidate)==checker.title_key(entry) || checker.descriptor(candidate)!=card["identity"]
    observed=checker.matched(checker.features(entry),checker.features(candidate))
    facts=card.fetch("facts")
    return unless facts.is_a?(Array) && facts.size.between?(1,2) && facts.uniq==facts &&
      (facts-observed).empty? && facts.any? { |fact| CONTRACT.strong_fact?(fact["type"]) }
    candidate
  rescue KeyError, TypeError
    nil
  end

  def descriptor(entry)
    row={"ref"=>self.class.reference(entry),"title"=>entry.display_title.to_s.squish,"artist"=>entry.display_artist.to_s.squish,"year"=>entry.display_year}
    row if CONTRACT.entry?(row)
  end

  def title_key(entry) = [entry.kind,MediaText.normalize(entry.display_title),MediaText.normalize(entry.display_artist),entry.display_year]

  def features(entry)
    details=entry.catalog_details
    topics={"genre"=>details[:genres],"tag"=>details[:tags],"label"=>details[:record_labels]}
    rows=topics.flat_map do |type,names|
      Array(names).grep(String).filter_map do |name|
        name=name.squish
        key=MediaText.normalize(name)
        {"type"=>type,"key"=>key,"value"=>name} if CONTRACT.text?(name,80) && key.present?
      end
    end
    %w[artist performer composer arranger producer].each do |type|
      LocalMusicIdentity.people(entry,type).each do |person|
        name=person.fetch("name").to_s.squish
        key=MediaText.normalize(name)
        next unless CONTRACT.text?(name,80) && key.present? && key!="various artists"
        rows << {"type"=>type,"key"=>key,"value"=>name,"id"=>person["id"],"ambiguous"=>person["ambiguous"]}
      end
    end
    rows.uniq.sort_by { |row| [row["type"],row["key"],row["id"].to_s,row["value"]] }
  end

  def matched(left,right)
    facts=left.flat_map do |origin|
      right.filter_map do |candidate|
        type=origin.fetch("type")
        next unless type==candidate["type"]
        if origin.key?("id")
          next if origin["ambiguous"] || candidate["ambiguous"]
          if origin["id"] && candidate["id"]
            next unless origin["id"]==candidate["id"]
          else
            next unless origin["key"]==candidate["key"]
            type="#{type}_name"
          end
        else
          next unless origin["key"]==candidate["key"]
        end
        {"type"=>type,"value"=>origin.fetch("value")}
      end
    end
    facts.uniq.sort_by { |fact| [-WEIGHTS.fetch(fact["type"],1),fact["type"],fact["value"]] }.first(8)
  end

  def publication(result)
    CONTRACT.validate_result(inventory,result)
    result.fetch("selections").map do |selection|
      row=candidates.find { |value| value["ref"]==selection["ref"] }
      {"ref"=>row.fetch("ref"),"identity"=>row.except("facts"),"facts"=>selection.fetch("evidence").map { |i| row.fetch("facts").fetch(i) }}
    end
  end
end
