import QtQuick
import Quickshell

// Serviço leve: instancia a tela idle APENAS quando o monitor TABLET está conectado.
// Sem o TABLET conectado, nenhum timer, janela ou processo é criado (0% CPU).
Item {
  id: root

  property var shell: null

  Variants {
    model: Quickshell.screens

    Item {
      id: screenEntry
      required property var modelData
      readonly property bool isTabletScreen: modelData !== null
        && (String(modelData.name) === "TABLET" || String(modelData.name).indexOf("HEADLESS-") === 0)

      Loader {
        active: screenEntry.isTabletScreen
        sourceComponent: Component {
          TabletIdleSurface {
            screen: screenEntry.modelData
          }
        }
      }
    }
  }
}
