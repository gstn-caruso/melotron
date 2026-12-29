# Obsolete queued jobs can finish safely across a rolling deployment.
# Never append historical observations again.
class CaptureImdbRatingsJob < ApplicationJob
  def perform; end
end
