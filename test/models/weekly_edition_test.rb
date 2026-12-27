require "test_helper"

class WeeklyEditionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  class FailingAdapter < ActiveJob::QueueAdapters::TestAdapter
    def enqueue(_job)
      raise ActiveJob::EnqueueError, "queue unavailable"
    end
  end

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_model = ENV["MELOTRON_OLLAMA_MODEL"]
    ENV["MELOTRON_MEDIA_SOURCE"] = "library-test"
    ENV["MELOTRON_OLLAMA_MODEL"] = "test-model"
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_OLLAMA_MODEL"] = @old_model
  end

  test "una edición solicitada conserva una sola solicitud reciente" do
    edition = edition_for_current_week

    assert_enqueued_jobs 1, only: GenerateWeeklyEditionJob do
      edition.request_generation
      WeeklyEdition.find(edition.id).request_generation
    end

    assert edition.reload.requested_at.present?
  end

  test "la selección guardada no vuelve a solicitar generación" do
    edition = edition_for_current_week
    edition.update!(shelves: [{ "title" => "Selección", "ids" => ["m1"] }])

    assert_no_enqueued_jobs(only: GenerateWeeklyEditionJob) { edition.request_generation }
    assert_nil edition.reload.requested_at
  end

  test "la recuperación solo vuelve a pedir solicitudes vencidas de la semana y fuente actuales" do
    stale = create_edition(requested_at: 16.minutes.ago, locale: "es")
    recent = create_edition(requested_at: 2.minutes.ago, locale: "en")
    create_edition(source_key: "other-source", requested_at: 20.minutes.ago)
    create_edition(week: 1.week.ago.to_date.beginning_of_week, requested_at: 20.minutes.ago)
    create_edition(requested_at: nil, locale: "en")
    create_edition(requested_at: 20.minutes.ago, shelves: [{ "title" => "Lista", "ids" => ["m1"] }])

    assert_enqueued_jobs 1, only: GenerateWeeklyEditionJob do
      assert_enqueued_with(job: GenerateWeeklyEditionJob, args: [stale.id]) do
        RecoverWeeklyEditionsJob.perform_now
      end
    end
    assert stale.reload.requested_at.after?(recent.reload.requested_at)
  end

  test "los trabajos de la misma edición comparten un límite de concurrencia" do
    first = edition_for_current_week
    second = edition_for_current_week

    assert_equal GenerateWeeklyEditionJob.new(first.id).concurrency_key,
      GenerateWeeklyEditionJob.new(first.id).concurrency_key
    assert_not_equal GenerateWeeklyEditionJob.new(first.id).concurrency_key,
      GenerateWeeklyEditionJob.new(second.id).concurrency_key
    assert_equal 1, GenerateWeeklyEditionJob.concurrency_limit
    assert_equal :discard, GenerateWeeklyEditionJob.concurrency_on_conflict
  end

  test "la recuperación periódica reintenta una solicitud cuyo encolado falló" do
    edition = edition_for_current_week
    adapter = GenerateWeeklyEditionJob.queue_adapter
    GenerateWeeklyEditionJob.queue_adapter = FailingAdapter.new

    assert_not edition.request_generation
    assert edition.reload.requested_at.present?

    GenerateWeeklyEditionJob.queue_adapter = adapter
    travel 16.minutes do
      assert_enqueued_with(job: GenerateWeeklyEditionJob, args: [edition.id]) do
        RecoverWeeklyEditionsJob.perform_now
      end
    end
  ensure
    GenerateWeeklyEditionJob.queue_adapter = adapter
  end

  private

  def edition_for_current_week
    create_edition
  end

  def create_edition(**attributes)
    Profile.create!(name: "Weekly #{SecureRandom.hex(4)}").weekly_editions.create!(
      source_key: MediaSource.new.key, week: Date.current.beginning_of_week, **attributes
    )
  end
end
