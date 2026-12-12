class MediaDiscussion
  PAGE_SIZE = 25

  attr_reader :comments, :before, :next_before, :average, :count, :rating

  def initialize(title, profile:, before: nil)
    @before = Integer(before.to_s, 10, exception: false)
    scope = title.media_comments.order(id: :desc)
    scope = scope.where(id: ...@before) if @before
    @comments = scope.includes(:profile).limit(PAGE_SIZE + 1).to_a
    if @comments.size > PAGE_SIZE
      @comments.pop
      @next_before = @comments.last.id
    end

    @average, @count = title.media_ratings.pick(Arel.sql("AVG(rating)"), Arel.sql("COUNT(*)"))
    @rating = title.media_ratings.where(profile: profile).pick(:rating)
  end
end
