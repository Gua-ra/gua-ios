//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import UIKit

extension ServiceCards {
    convenience init(clientProxy: ClientProxyProtocol, store: ServiceCardsStoreProtocol) {
        self.init(userID: clientProxy.userID,
                  approvals: GuaDeployment.current.serviceCardApprovals,
                  api: ServiceCardsAPI(),
                  store: store,
                  joinedRoomIDsPublisher: clientProxy.staticRoomSummaryProvider.roomListPublisher
                      .receive(on: DispatchQueue.main)
                      .map { rooms in Set(rooms.filter(\.isJoined).map(\.id)) }
                      .removeDuplicates()
                      .eraseToAnyPublisher(),
                  hasLeftRoom: { roomID in
                      switch await clientProxy.roomForIdentifier(roomID) {
                      case .left, .banned, .invited, .knocked: true
                      // Nil does not mean that the user left. The room can be missing until the next sync, for example after the cache is cleared.
                      case .joined, nil: false
                      }
                  },
                  foregroundPublisher: NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
                      .map { _ in }
                      .eraseToAnyPublisher())
    }
}
