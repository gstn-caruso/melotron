require "net/http"
require "tmpdir"

# Reads only the daily ratings dataset, retaining just the requested titles.
class ImdbRatingsDataset
  def initialize(http: Net::HTTP)
    @dataset = ImdbDataset.new(headers: { ImdbDataset::RATINGS => ImdbDataset::RATINGS_HEADER }, http: http,
      max_dataset_bytes: 64.megabytes, max_uncompressed_bytes: 512.megabytes,
      max_download_seconds: 180, max_read_seconds: 180)
  end

  def ratings_for(ids, directory: nil)
    return {} if ids.empty?
    return read(directory, ids) if directory

    Dir.mktmpdir("melotron-imdb-ratings") do |folder|
      @dataset.download(ImdbDataset::RATINGS, folder)
      read(folder, ids)
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Zlib::Error => error
    raise ImdbDataset::Unavailable, "No se pudo actualizar el puntaje de IMDb (#{error.class})."
  end

  private

  def read(directory, ids)
    wanted = ids.to_set
    ratings = {}
    @dataset.each_row(directory, ImdbDataset::RATINGS) do |id, score, votes|
      next unless wanted.include?(id)

      rating = ImdbItems.community_rating(score)
      count = Integer(votes, 10, exception: false)
      next unless rating && count&.positive?

      pair = [rating, count]
      raise ImdbDataset::Unavailable, "Puntajes incompatibles para un título IMDb." if ratings.key?(id) && ratings[id] != pair

      ratings[id] = pair
    end
    ratings
  end
end
