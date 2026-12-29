require "test_helper"
require "tmpdir"

class LibraryAuditTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @root = Dir.mktmpdir
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @admin = Profile.create!(name: "Administrator", password: "synthetic-password")
    @other = Profile.create!(name: "Viewer", password: "synthetic-password")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    sign_in(@admin)
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @old_admins
    FileUtils.remove_entry(@root) if File.exist?(@root)
  end

  test "only an explicitly configured and password authenticated administrator can access the independent panel" do
    get "/administracion"
    assert_response :success
    assert_select "h1", text: "Administración"
    assert_select "a[href='/administracion']", text: "Administración"
    sign_in(@other)
    get "/administracion"
    assert_response :forbidden
    assert_no_enqueued_jobs { post "/administracion/auditoria" }
    assert_response :forbidden
    get catalog_home_path
    assert_select "a[href='/administracion']", count: 0
    ENV.delete("MELOTRON_ADMIN_PROFILE_IDS")
    sign_in(@admin)
    get "/administracion"
    assert_response :forbidden
    weak = Profile.create!(name: "Passwordless")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = weak.id.to_s
    post sign_in_path, params: { profile_id: weak.id }
    get "/administracion"
    assert_response :forbidden
    patch password_profiles_path, params: { password: "synthetic-password" }
    assert_response :forbidden
    assert_nil weak.reload.password_digest
    # Simulate an operator provisioning a password, not self-service enrollment.
    weak.update!(password: "synthetic-password")
    get "/administracion"
    assert_redirected_to sign_in_path(perfil: weak.id)
    sign_in(weak)
    get "/administracion"
    assert_response :success
  end

  test "bounded background inspections preserve findings and distinguish a confirmed missing file from transient access" do
    12.times { |i| File.binwrite(File.join(@root, "Film #{i}.mkv"), "invalid media") }
    File.binwrite(File.join(@root, "Missing.mkv"), "old")
    LibraryScan.new(@source).call
    File.delete(File.join(@root, "Missing.mkv"))
    LibraryScan.new(@source).call
    transient = MediaItem.in_source(@source).find_by!(relative_path: "Film 0.mkv")
    File.delete(File.join(@root, transient.relative_path))

    assert_enqueued_jobs 1, only: LibraryAuditJob do
      post audit_library_path
      assert_response :redirect
    end
    assert_no_enqueued_jobs { post audit_library_path }
    assert_empty LibraryAuditObservation.all
    perform_enqueued_jobs(only: LibraryAuditJob)
    first = LibraryAuditRun.latest(@source)
    assert first.completed?
    assert_equal 10, first.checked_count
    assert_equal "inaccessible", transient.reload.library_audit_observation.status
    assert transient.available?
    assert MediaItem.where(source_key: @source.key, available: false).sole.relative_path == "Missing.mkv"

    post audit_library_path
    perform_enqueued_jobs(only: LibraryAuditJob)
    assert_equal 12, LibraryAuditObservation.where.not(checked_at: nil).count
    observations = LibraryAuditObservation.count
    File.rename(@root, @root + "-offline")
    begin
      assert_no_enqueued_jobs { get administration_path }
      assert_response :success
      assert_includes response.body, "Missing.mkv"
      assert_includes response.body, "Film 0.mkv"
      assert_includes response.body, "Acceso fallido"
      post audit_library_path
      perform_enqueued_jobs(only: LibraryAuditJob)
      assert_equal "source_unavailable", LibraryAuditRun.latest(@source).error_code
      assert_equal observations, LibraryAuditObservation.count
      assert transient.reload.available?
    ensure
      File.rename(@root + "-offline", @root)
    end
  end

  test "individual checksum verification is explicit and exact matches are tied to the indexed revision" do
    # A short silent audio fixture exercises real ffprobe without using catalog media.
    first_path = File.join(@root, "One.wav")
    assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "anullsrc=r=8000:cl=mono",
      "-t", "0.2", "-c:a", "pcm_s16le", first_path)
    FileUtils.cp(first_path, File.join(@root, "Two.wav"))
    LibraryScan.new(@source).call
    first, second = MediaItem.in_source(@source).order(:id)
    get administration_path
    assert_includes response.body, "1 grupo de posibles duplicados"
    assert_includes response.body, "0 grupos de duplicados exactos comprobados"
    [first, second].each do |item|
      post audit_library_path, params: { item_id: item.id, checksum: "1" }
      perform_enqueued_jobs(only: LibraryAuditJob)
      assert_equal "ok", item.reload.library_audit_observation.status
      assert_match(/\A[0-9a-f]{64}\z/, item.library_audit_observation.sha256)
      assert_nil item.file_metadata
    end
    get administration_path
    assert_includes response.body, "1 grupo de duplicados exactos comprobados"
    checksum_at = first.library_audit_observation.checksum_checked_at
    File.delete(first_path)
    post audit_library_path, params: { item_id: first.id }
    perform_enqueued_jobs(only: LibraryAuditJob)
    assert_equal "inaccessible", first.reload.library_audit_observation.status
    assert_equal checksum_at, first.library_audit_observation.checksum_checked_at
    get administration_path
    assert_includes response.body, "1 grupo de duplicados exactos comprobados"
    first.update!(file_modified_at: first.file_modified_at + 1.second)
    get administration_path
    assert_includes response.body, "0 grupos de duplicados exactos comprobados"
    foreign = second.dup
    foreign.update!(source_key: "another-source")
    assert_no_enqueued_jobs { post audit_library_path, params: { item_id: foreign.id, checksum: "1" } }
    assert_response :not_found
  end

  test "a server observed playback failure is retained without recording any user identity" do
    File.binwrite(File.join(@root, "Film.mkv"), "media")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    File.delete(File.join(@root, item.relative_path))
    sign_in(@other)
    get media_stream_path(item)
    assert_response :not_found
    observation = item.reload.library_audit_observation
    assert observation.playback_failed_at
    assert_nil observation.checked_at
    sign_in(@admin)
    get administration_path
    assert_includes response.body, "Último fallo de acceso durante reproducción"
    assert_not_includes response.body, @other.name
  end

  test "same identity is only a duplicate candidate, and interrupted runs can be restarted" do
    File.binwrite(File.join(@root, "Edition one.mkv"), "one")
    File.binwrite(File.join(@root, "Edition two.mkv"), "two longer")
    LibraryScan.new(@source).call
    MediaItem.in_source(@source).update_all(imdb_id: "tt1234567")
    get administration_path
    assert_includes response.body, "1 grupo de películas con la misma identidad IMDb"
    assert_includes response.body, "0 grupos de duplicados exactos comprobados"
    run = LibraryAuditRun.request!(@source)
    run.running!
    get administration_path
    assert_equal "interrupted", run.reload.error_code
    assert run.failed?
    assert_enqueued_jobs 1, only: LibraryAuditJob do
      post audit_library_path
    end
  end

  private

  def sign_in(profile)
    post sign_in_path, params: { profile_id: profile.id, password: "synthetic-password" }
  end

  def queue_adapter_for_test
    ActiveJob::QueueAdapters::TestAdapter.new
  end
end
