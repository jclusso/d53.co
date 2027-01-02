require 'test_helper'

class QueriesHelperTest < ActionView::TestCase
  test 'readable_duration uses at most two units' do
    {
      0 => '0 sec', 59 => '59 sec', 60 => '1 min', 299 => '4 min',
      3600 => '1 hr', 13_493 => '3 hr 44 min', 86_400 => '1 day',
      86_460 => '1 day', 180_000 => '2 days 2 hr', 604_800 => '7 days'
    }.each { |seconds, text| assert_equal text, readable_duration(seconds) }
  end

  test 'follow_up_path leads to a lookup on the same server' do
    assert_equal '/google/a/_dmarc.d53.co',
                 follow_up_path('A', '_dmarc.D53.co', server: 'Google')
    assert_equal '/google/ptr/2606:4700::1111',
                 follow_up_path('PTR', '2606:4700::1111', server: 'Google')
  end

  test 'follow_up_path is nil for a name that cannot be looked up' do
    ['0/25.2.0.192.in-addr.arpa', 'caf\\195.d53.co', 'a@b.co'].each do |name|
      assert_nil follow_up_path('A', name, server: 'Google')
    end
    assert_nil follow_up_path(nil, 'd53.co', server: 'Google')
  end
end
