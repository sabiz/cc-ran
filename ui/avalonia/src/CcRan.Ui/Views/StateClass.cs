using Avalonia;

namespace CcRan.Ui.Views;

/// <summary>
/// 文字列のバインディングから、スタイルのクラスを 1 つ付ける（Avalonia の <c>Classes</c> はバインドできないため）。
/// 値が変わると、前の値のクラスを外して新しい値のクラスを付ける。例：<c>views:StateClass.Name="{Binding AttentionClass}"</c>。
/// </summary>
public sealed class StateClass : AvaloniaObject
{
    public static readonly AttachedProperty<string?> NameProperty =
        AvaloniaProperty.RegisterAttached<StateClass, StyledElement, string?>("Name");

    static StateClass() => NameProperty.Changed.AddClassHandler<StyledElement, string?>(OnNameChanged);

    public static string? GetName(StyledElement element) => element.GetValue(NameProperty);

    public static void SetName(StyledElement element, string? value) => element.SetValue(NameProperty, value);

    private static void OnNameChanged(StyledElement element, AvaloniaPropertyChangedEventArgs<string?> e)
    {
        if (e.OldValue.GetValueOrDefault() is { Length: > 0 } old)
        {
            element.Classes.Remove(old);
        }

        if (e.NewValue.GetValueOrDefault() is { Length: > 0 } value)
        {
            element.Classes.Add(value);
        }
    }
}
