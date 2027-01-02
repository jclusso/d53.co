require 'test_helper'

class SessionHistoryTest < ActiveSupport::TestCase
  test 'recent lists a group once among the other lookups' do
    oldest = create_query(created_at: 3.minutes.ago)
    overview = Overview.create!(
      domain: 'd53.co', server: 'Google', session_id: 'me', created_at: 2.minutes.ago
    )
    2.times { create_query(query_group: overview) }
    newest = create_query(created_at: 1.minute.ago)

    assert_equal [newest, overview, oldest], recent
    assert_equal [newest, overview], recent(limit: 2)
  end

  test 'recent leaves out other sessions' do
    Overview.create!(domain: 'd53.co', server: 'Google', session_id: 'other')
    assert_empty recent
    assert_empty SessionHistory.recent('', limit: 25)
  end

  private

  def recent(limit: 25)
    SessionHistory.recent('me', limit: limit)
  end

  def create_query(**attributes)
    Query.create!(
      domain: 'd53.co', type: 'A', server: 'Google', session_id: 'me', **attributes
    )
  end
end
