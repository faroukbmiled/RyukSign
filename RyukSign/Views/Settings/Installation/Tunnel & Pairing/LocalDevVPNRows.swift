//
//  LocalDevVPNRows.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct LocalDevVPNRows: View {
	var body: some View {
		if LoopbackVPN.isAppInstalled {
			RowButton(String.localized("Connect to LocalDevVPN"), systemImage: "link", action: LoopbackVPN.connect)
		} else {
			RowButton(String.localized("Download LocalDevVPN"), systemImage: "arrow.down.app") {
				UIApplication.open(LoopbackVPN.appStoreURL)
			}
			RowButton(String.localized("LocalDevVPN on GitHub"), systemImage: "chevron.left.forwardslash.chevron.right") {
				UIApplication.open(LoopbackVPN.gitHubURL)
			}
		}
	}
}
