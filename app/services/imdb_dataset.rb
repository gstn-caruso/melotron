require "net/http"
require "timeout"
require "zlib"

# Transport and bounded streaming of the official IMDb files. No catalog matching.
class ImdbDataset
  class Unavailable < StandardError; end

  DATA_HOST = "https://datasets.imdbws.com/".freeze
  RATINGS = "title.ratings.tsv.gz".freeze
  RATINGS_HEADER = %w[tconst averageRating numVotes].freeze
  MAX_DATASET_BYTES = 500.megabytes
  MAX_UNCOMPRESSED_BYTES = 4.gigabytes
  MAX_LINE_BYTES = 64.kilobytes
  MAX_DOWNLOAD_SECONDS = 600
  MAX_READ_SECONDS = 600

  def initialize(headers:, http: Net::HTTP, max_dataset_bytes: MAX_DATASET_BYTES, max_uncompressed_bytes: MAX_UNCOMPRESSED_BYTES,
      max_line_bytes: MAX_LINE_BYTES, max_download_seconds: MAX_DOWNLOAD_SECONDS, max_read_seconds: MAX_READ_SECONDS)
    @headers = headers
    @http = http
    @max_dataset_bytes = max_dataset_bytes
    @max_uncompressed_bytes = max_uncompressed_bytes
    @max_line_bytes = max_line_bytes
    @max_download_seconds = max_download_seconds
    @max_read_seconds = max_read_seconds
  end

  def each_row(directory, filename)
    header_expected = @headers.fetch(filename)
    path = File.join(directory, filename)
    raise Unavailable, "Dataset IMDb #{filename} excede el límite." if File.size(path) > @max_dataset_bytes

    Timeout.timeout(@max_read_seconds, Unavailable, "Lectura de IMDb #{filename} excedió el plazo.") do
      Zlib::GzipReader.open(path, encoding: "UTF-8") do |file|
        read_bytes = 0
        header = nil
        while (line = file.gets(@max_line_bytes + 1))
          read_bytes += line.bytesize
          if line.bytesize > @max_line_bytes || read_bytes > @max_uncompressed_bytes
            raise Unavailable, "Dataset IMDb #{filename} excede el límite descomprimido."
          end

          fields = line.chomp.split("\t", -1)
          unless header
            header = fields
            raise Unavailable, "Cabecera inválida del dataset IMDb #{filename}." unless header == header_expected
            next
          end
          raise Unavailable, "Fila inválida del dataset IMDb #{filename}." unless fields.size == header.size

          yield fields
        end
        raise Unavailable, "Dataset IMDb #{filename} vacío." unless header
      end
    end
  end

  def download(filename, directory)
    @headers.fetch(filename)
    uri = URI.join(DATA_HOST, filename)
    Timeout.timeout(@max_download_seconds, Unavailable, "Descarga de IMDb #{filename} excedió el plazo.") do
      File.open(File.join(directory, filename), "wb") do |file|
        @http.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
          http.request(Net::HTTP::Get.new(uri, "Accept-Encoding" => "identity")) do |response|
            raise Unavailable, "IMDb devolvió HTTP #{response.code} al descargar #{filename}." unless response.is_a?(Net::HTTPSuccess)
            declared = response.content_length
            raise Unavailable, "Dataset IMDb #{filename} excede el límite." if declared && declared > @max_dataset_bytes

            received = 0
            response.read_body do |chunk|
              received += chunk.bytesize
              raise Unavailable, "Dataset IMDb #{filename} excede el límite." if received > @max_dataset_bytes

              file.write(chunk)
            end
            raise Unavailable, "Descarga incompleta de IMDb #{filename}." if declared && declared != received
          end
        end
      end
    end
  end
end
