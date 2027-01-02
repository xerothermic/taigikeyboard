//
//  EmojiCollectionCell.swift
//  ISEmojiView
//
//  Created by Beniamin Sarkisyan on 01/08/2018.
//

import Foundation
import UIKit

class EmojiCollectionCell: UICollectionViewCell {
    // MARK: - Private variables

    private let emojiView = EmojiDrawingView() // TaigiKeyboard: local patch

    // MARK: - Override functions

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setupView()
    }

    // MARK: - Internal functions

    func setEmoji(_ emoji: String) {
        emojiView.emoji = emoji
        accessibilityLabel = emoji
    }

    // MARK: - Private functions

    private func setupView() {
        emojiView.frame = bounds
        emojiView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(emojiView)
        // As the label did for VoiceOver.
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }
}
