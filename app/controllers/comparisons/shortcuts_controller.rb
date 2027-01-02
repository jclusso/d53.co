class Comparisons::ShortcutsController < ApplicationController
  include LimitsLookups
  include RefusesPrefetch

  self.lookups_per_request = Query::SERVERS.size

  def create
    query = Query.new(params.permit(:type, :domain_name))
    query.server = 'Cloudflare'
    query.session_id = ensure_session_id

    if query.valid?
      redirect_to Comparison.look_up!(query)
    else
      not_found
    end
  end
end
