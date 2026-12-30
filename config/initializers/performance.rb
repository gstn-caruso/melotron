require Rails.root.join("lib/melotron_performance")

if MelotronPerformance.enabled?
  Rails.application.config.middleware.insert_before ActionDispatch::ShowExceptions, MelotronPerformance::RequestMiddleware
  MelotronPerformance.subscribe!
end
