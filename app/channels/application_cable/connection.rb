module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = find_authenticated_user
    end

    private

    def find_authenticated_user
      session_token = cookies.signed[:session_token]
      return reject_unauthorized_connection unless session_token

      session = Session.find_by(id: session_token)
      return reject_unauthorized_connection unless session

      session.user || reject_unauthorized_connection
    end
  end
end
