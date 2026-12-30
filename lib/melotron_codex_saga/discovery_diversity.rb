module MelotronCodexSaga
  # A model supplies ranked eligible candidates, never required categories.
  # Selection is reproducible: explicit direct relations outweigh broad
  # connections; repeated primary motives and formats lose priority.
  class DiscoveryDiversity
    STRENGTH = { "soundtrack" => 5, "composer" => 5, "video_about" => 5, "franchise" => 5,
      "adaptation" => 5, "performer" => 5, "shared_performer" => 4, "director" => 4, "subject" => 4, "screenwriter" => 4, "cinematographer" => 4, "cast" => 3 }.freeze
    MAX_PER_REASON = 2

    COLLABORATOR = %w[screenwriter cinematographer cast].freeze

    def self.primary_fact(candidate)
      candidate.fetch("evidence").max_by { |fact| STRENGTH.fetch(fact.fetch("relation")) }.fetch("relation")
    end

    def self.primary_reason(candidate)
      relation = primary_fact(candidate)
      COLLABORATOR.include?(relation) ? "collaborator" : relation
    end

    def self.diverse?(candidates)
      candidates.group_by { |candidate| primary_reason(candidate) }.values.all? { |group| group.size <= MAX_PER_REASON }
    end

    def initialize(candidates)
      @candidates = candidates
    end

    def select(limit:)
      remaining = @candidates.each_with_index.to_a
      result = []
      reasons = Hash.new(0)
      formats = Hash.new(0)
      while result.size < limit
        eligible = remaining.reject { |candidate, _rank| reasons[self.class.primary_reason(candidate)] >= MAX_PER_REASON }
        break if eligible.empty?
        candidate, rank = eligible.max_by do |row, position|
          motive = self.class.primary_reason(row)
          corroboration = [row.fetch("evidence").map { |fact| fact.fetch("relation") }.uniq.size - 1, 2].min
          strength = STRENGTH.fetch(self.class.primary_fact(row)) * 10 + corroboration * 5
          quality = strength - reasons[motive] * 20 - formats[row.fetch("kind")] * 8
          # Agent ordering is the final tie-breaker for comparable evidence.
          [quality, -position]
        end
        remaining.delete([candidate, rank])
        reasons[self.class.primary_reason(candidate)] += 1
        formats[candidate.fetch("kind")] += 1
        result << candidate
      end
      result
    end
  end
end
