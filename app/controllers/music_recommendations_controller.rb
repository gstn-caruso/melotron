class MusicRecommendationsController < ApplicationController
  def show
    @cards = MusicRecommendationFeed.new(current_profile, source).cards
  end
end
