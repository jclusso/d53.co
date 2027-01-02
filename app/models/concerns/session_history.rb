# What a lookup and a group of lookups share by being listed as one entry in a
# visitor's recent lookups.
module SessionHistory
  extend ActiveSupport::Concern

  included do
    scope :for_session, ->(session_id) {
      session_id.present? ? where(session_id: session_id) : none
    }
  end

  # The newest entries, where a group counts as one.
  def self.recent(session_id, limit:)
    [Query.ungrouped, QueryGroup].flat_map do |entries|
      entries.for_session(session_id).order(created_at: :desc).limit(limit).to_a
    end.max_by(limit, &:created_at)
  end

  def owned_by?(session_id)
    session_id.present? && self.session_id == session_id
  end

  def duration_ms
    "#{(duration || 0).to_fs(:delimited)} ms"
  end
end
