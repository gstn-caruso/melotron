module MediaText
  def self.normalize(value)
    I18n.transliterate(value.to_s).downcase.gsub(/[^a-z0-9]+/, " ").strip
  end

  def self.year(value)
    value.to_s[/\b(?:18|19|20)\d{2}\b/]&.to_i
  end

  def self.without_year(value)
    value.to_s.sub(/\s*\((?:18|19|20)\d{2}\)\s*\z/, "").strip
  end
end
