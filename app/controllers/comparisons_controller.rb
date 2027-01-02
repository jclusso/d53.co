class ComparisonsController < ApplicationController
  include LimitsLookups

  self.lookups_per_request = Query::SERVERS.size

  def show
    @comparison = Comparison.includes(:queries).find(params[:id])
    @query = Query.new(@comparison.slice(:domain, :type))
  end

  def create
    @query = Query.new(params.require(:query).permit(:domain, :type, :server))
    @query.server ||= 'Cloudflare'
    @query.session_id = ensure_session_id

    if @query.valid?
      redirect_to Comparison.look_up!(@query)
    else
      render 'queries/index', status: :unprocessable_entity
    end
  end

  def destroy
    Comparison.for_session(session.id.to_s).find(params[:id]).destroy!

    redirect_to root_path
  end
end
