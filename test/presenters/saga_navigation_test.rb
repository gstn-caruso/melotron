require "test_helper"

class SagaNavigationTest < ActiveSupport::TestCase
  test "return origin accepts only local nonplaying catalogue and detail routes" do
    ["/inicio?categoria=Anime#catalog_saga_2", "/explorar?carpeta=Anime&orden=year", "/sagas", "/coleccion/2?temporada=ova", "/titulo/3"].each do |path|
      assert_equal path, SagaNavigation.safe_origin(path)
    end
    ["https://example.invalid", "//example.invalid", "/\\example.invalid", "/%2fexample.invalid", "/sagas/1", "/salir",
      "/titulo/2?reproducir=1", "/titulo/2?%72eproducir=1", "/coleccion/1?return_url=/sagas/2",
      "/inicio?return_url=%2F%2Fexample.invalid", "/inicio\n", "/titulo/2?temporada=invalid", "/explorar?" + "x"*2048].each do |path|
      assert_nil SagaNavigation.safe_origin(path), path.inspect
    end
  end
end
