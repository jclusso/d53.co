require 'test_helper'

class Comparisons::ShortcutsControllerTest < ActionDispatch::IntegrationTest
  test 'should compare every server' do
    with_dns_response(->(type, _) { dns_answer('d53.co', type) }) do
      get '/compare/Mx/d53.co'
    end

    comparison = Comparison.last
    assert_redirected_to comparison_path(comparison)
    assert_equal 'MX', comparison.type
    assert comparison.session_id.present?
  end

  test 'should 404 when the domain or type is invalid' do
    assert_no_difference('Query.count') do
      %w[/compare/a/a..b /compare/x/d53.co /compare/d53.co].each do |path|
        get path
        assert_response :not_found, path
      end
    end
  end

  test 'should refuse a prefetch without running a lookup' do
    assert_no_difference('Query.count') do
      get '/compare/a/d53.co', headers: { 'Sec-Purpose' => 'prefetch' }
    end
    assert_response :service_unavailable
  end
end
