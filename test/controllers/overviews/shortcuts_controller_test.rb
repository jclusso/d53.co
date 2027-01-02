require 'test_helper'

class Overviews::ShortcutsControllerTest < ActionDispatch::IntegrationTest
  test 'should look up with and without a server' do
    { '/all/8.8.4.4' => 'Cloudflare', '/GoOgLe/all/8.8.4.4' => 'Google' }.each do |path, server|
      assert_difference('Overview.count') { get path }
      overview = Overview.find_by!(server: server)
      assert_redirected_to overview_path(overview)
      assert overview.session_id.present?
    end
  end

  test 'should 404 when the domain or server is invalid' do
    assert_no_difference('Query.count') do
      %w[/all/a..b /all/%20 /flarecloud/all/d53.co].each do |path|
        get path
        assert_response :not_found, path
      end
    end
  end

  test 'should refuse a prefetch without running a lookup' do
    assert_no_difference('Query.count') do
      get '/all/d53.co', headers: { 'Sec-Purpose' => 'prefetch' }
    end
    assert_response :service_unavailable
    assert_equal 'no-store', response.headers['Cache-Control']
  end
end
