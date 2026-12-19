#ifndef LAB_THEME_H
#define LAB_THEME_H

/* RX65: static grayscale appearance; UIKit 5.1-compatible. No blur,
 * animated layers, external artwork, or effects on the video renderer. */
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

static inline UIColor *LabGray(CGFloat value) {
    return [UIColor colorWithWhite:value alpha:1.0];
}
static inline void LabButtonTheme(UIButton *button, BOOL primary, CGFloat fontSize) {
    button.backgroundColor=LabGray(primary?0.90:0.12);
    [button setTitleColor:LabGray(primary?0.06:0.94) forState:UIControlStateNormal];
    [button setTitleColor:LabGray(primary?0.30:0.65) forState:UIControlStateHighlighted];
    [button setTitleColor:LabGray(primary?0.40:0.48) forState:UIControlStateDisabled];
    button.titleLabel.font=[UIFont boldSystemFontOfSize:fontSize];
    button.titleLabel.adjustsFontSizeToFitWidth=YES;
    button.layer.cornerRadius=8;
    button.layer.borderWidth=1;
    button.layer.borderColor=[LabGray(primary?0.90:0.25) CGColor];
    button.clipsToBounds=YES;
}
static inline void LabProfileTheme(UIButton *button, BOOL selected) {
    button.backgroundColor=LabGray(selected?0.20:0.085);
    button.layer.borderWidth=selected?2:1;
    button.layer.borderColor=[LabGray(selected?0.85:0.20) CGColor];
}
static inline void LabOverlayTheme(UIButton *button) {
    LabButtonTheme(button,NO,16);
    button.backgroundColor=[UIColor colorWithWhite:0.055 alpha:0.94];
    button.layer.borderColor=[LabGray(0.38) CGColor];
}
static inline void LabSegmentTheme(UISegmentedControl *control) {
    control.segmentedControlStyle=UISegmentedControlStyleBar;
    control.tintColor=LabGray(0.24);
}
#endif
