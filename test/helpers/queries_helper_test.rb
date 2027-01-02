require 'test_helper'

class QueriesHelperTest < ActionView::TestCase
  test 'readable_duration uses at most two units' do
    {
      0 => '0 sec', 59 => '59 sec', 60 => '1 min', 299 => '4 min',
      3600 => '1 hr', 13_493 => '3 hr 44 min', 86_400 => '1 day',
      86_460 => '1 day', 180_000 => '2 days 2 hr', 604_800 => '7 days'
    }.each { |seconds, text| assert_equal text, readable_duration(seconds) }
  end
end
