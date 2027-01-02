class Overviews::ShortcutsController < ApplicationController
  include LimitsLookups
  include RefusesPrefetch

  self.lookups_per_request = Overview::TYPES.size

  def create
    query = Query.new(params.permit(:server, :domain_name))
    query.server ||= 'Cloudflare'
    query.type = 'A'
    query.session_id = ensure_session_id

    if query.valid?
      redirect_to Overview.look_up!(query)
    else
      not_found
    end
  end
end
