# Narrow candidate selection in SQL. The loaded rows still need identity
# validation: a matching hint alone never authorizes a local link.
class DirectorWorkLookup
  def self.for_ids(scopes, ids, include_hints: false)
    return {} if ids.empty?

    scopes.flat_map do |scope|
      field = scope.klass.base_class == CatalogGroup ? :media_collection_id : :media_item_id
      matches = scope.where(id: ImdbTitleMatch.where(imdb_id: ids).select(field))
        .or(scope.where(id: ImdbMatchDecision.where(imdb_id: ids, status: "confirmed").select(field)))
        .or(scope.where("json_extract(catalog_metadata, '$.sources.public_identity.imdb_id') IN (?)", ids))
      if include_hints
        matches = matches.or(scope.where(imdb_id: ids))
        ids.each do |id|
          matches = matches.or(scope.where("relative_path LIKE ?", "%#{id}%"))
        end
      end
      matches.with_catalog_metadata_identities.find_each.filter_map do |entry|
        id = CatalogPublicIdentity.imdb_reference(entry)
        id ||= entry.catalog_imdb_id if include_hints
        [id, entry] if ids.include?(id)
      end
    end.group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end
end
