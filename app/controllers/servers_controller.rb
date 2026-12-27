class ServersController < ApplicationController
  # Each try can take 5 seconds, and shows whether something answers at an address.
  rate_limit to: 20, within: 3.minutes, only: %i[create update], by: -> { current_account.id },
    with: -> { redirect_to root_path, status: :see_other, alert: "Too many tries. Wait 3 minutes, then try again." }

  before_action :find_server, only: %i[edit update destroy]

  def index
    @servers = current_account.servers.order(:name, :id)
    @readings = Reading.latest.where(server: @servers.unscope(:order)).index_by(&:server_id)
  end

  def new
    @server = current_account.servers.new
  end

  def create
    @server = current_account.servers.new
    save "#{settings[:name]} was added."
  end

  def edit
  end

  def update
    save "The changes were saved."
  end

  def destroy
    @server.destroy!
    redirect_to setting_path, status: :see_other, notice: "#{@server.name} was removed."
  end

  private

  def find_server
    @server = current_account.servers.find(params[:id]).without_unreadable_token
  end

  def settings
    params.expect(server: %i[name url token certificate])
  end

  def save(notice)
    @server.assign_settings(settings)
    if @server.connect_and_save
      redirect_to root_path, status: :see_other, notice: notice
    else
      render @server.persisted? ? :edit : :new, status: :unprocessable_content
    end
  end
end
