﻿﻿﻿using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion;

/// <summary>
/// Translates fixed text that was set in XAML (window titles, labels, buttons, tooltips) when a
/// window loads. Text set from code goes through <see cref="Loc.T"/> directly.
/// </summary>
internal static class LocTree
{
    public static void Register()
    {
        EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, _) => Translate((DependencyObject)sender)));
    }

    public static void Translate(DependencyObject root)
    {
        if (Loc.Current == "en") return;
        Visit(root);
    }

    private static void Visit(DependencyObject node)
    {
        switch (node)
        {
            case Window window when window.Title is { } title:
                window.Title = Loc.T(title);
                break;
            case TextBlock block when !string.IsNullOrEmpty(block.Text) && block.Inlines.Count <= 1
                                   && !BindingOperations.IsDataBound(block, TextBlock.TextProperty):
                block.Text = Loc.T(block.Text);
                break;
            case HeaderedContentControl headered when headered.Header is string header:
                headered.Header = Loc.T(header);
                break;
            case ContentControl control when control.Content is string content
                                          && !BindingOperations.IsDataBound(control, ContentControl.ContentProperty):
                control.Content = Loc.T(content);
                break;
        }
        if (node is FrameworkElement element && element.ToolTip is string tip)
            element.ToolTip = Loc.T(tip);
        foreach (object child in LogicalTreeHelper.GetChildren(node))
            if (child is DependencyObject d) Visit(d);
    }
}